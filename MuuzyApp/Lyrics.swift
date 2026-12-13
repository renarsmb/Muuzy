import AVFoundation
import Foundation

struct SongLyrics: Codable {
    enum Provider: String, Codable {
        case lrclib, lyricsOVH

        var title: String {
            switch self {
            case .lrclib: "LRCLIB"
            case .lyricsOVH: "Lyrics.ovh"
            }
        }

        var website: URL {
            switch self {
            case .lrclib: URL(string: "https://lrclib.net")!
            case .lyricsOVH: URL(string: "https://lyrics.ovh")!
            }
        }
    }

    struct Line: Codable, Identifiable {
        let id: Int
        let start: TimeInterval
        let text: String
        var end: TimeInterval?
        var beats: [TimeInterval]?
        var wordStarts: [TimeInterval?]?

        var wordTimings: [TimeInterval?] {
            let stored = wordStarts ?? (beats ?? []).map(Optional.some)
            return SongLyrics.words(in: text).indices.map { index in
                guard stored.indices.contains(index), let time = stored[index],
                      time.isFinite, time >= start, time < (end ?? .infinity) else { return nil }
                return time
            }
        }
    }

    let lines: [Line]
    let plainText: String?
    var provider: Provider? = nil

    static func words(in text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    func activeLine(at time: TimeInterval) -> Line? {
        var lower = lines.startIndex
        var upper = lines.endIndex
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if lines[middle].start <= time {
                lower = middle + 1
            } else {
                upper = middle
            }
        }
        guard lower > lines.startIndex, !lines[lower - 1].text.isEmpty else { return nil }
        let line = lines[lower - 1]
        if let end = line.end, time >= end { return nil }
        return line
    }

    static func parse(_ lrc: String) -> [Line] {
        let timestamp = #/\[(\d+)[:.]([0-5]\d)(?:[.:](\d{1,3}))?\]/#
        let offsetTag = #/\[offset:([+-]?\d+)\]/#
        let offset = lrc.firstMatch(of: offsetTag).flatMap { Double($0.1) } ?? 0

        var cues: [TimeInterval: [(text: String, words: [TimeInterval?])]] = [:]
        for row in lrc.split(whereSeparator: \.isNewline) {
            var rest = row[...].drop(while: { $0 == "\u{FEFF}" || $0.isWhitespace })
            var times: [TimeInterval] = []
            while let tag = rest.prefixMatch(of: timestamp),
                  let minutes = Double(tag.1), let seconds = Double(tag.2) {
                let fraction = tag.3.flatMap { Double("0.\($0)") } ?? 0
                let time = max(0, minutes * 60 + seconds + fraction - offset / 1000)
                if time.isFinite { times.append(time) }
                rest = rest[tag.range.upperBound...]
            }
            guard let firstTime = times.first else { continue }
            let content = parseWords(in: rest, offset: offset / 1000)
            for time in times where cues[time]?.contains(where: { $0.text == content.text }) != true {
                let shift = time - firstTime
                let timings = content.words.map { $0.map { max(time, $0 + shift) } }
                cues[time, default: []].append((content.text, timings))
            }
        }

        return cues.keys.sorted().enumerated().map { index, time in
            let parts = cues[time, default: []].filter { !$0.text.isEmpty }
            let timings = parts.flatMap(\.words)
            return Line(id: index, start: time, text: parts.map(\.text).joined(separator: "\n"),
                        wordStarts: timings.contains(where: { $0 != nil }) ? timings : nil)
        }
    }

    private static func parseWords(in source: Substring, offset: TimeInterval) -> (text: String, words: [TimeInterval?]) {
        let timestamp = #/<(\d+)[:.]([0-5]\d)(?:[.:](\d{1,3}))?>/#
        var text = ""
        var timings: [TimeInterval?] = []
        var cursor = source.startIndex
        var time: TimeInterval?
        func append(_ fragment: Substring) {
            text.append(contentsOf: fragment)
            let count = words(in: String(fragment)).count
            if count > 0 {
                timings.append(time)
                timings.append(contentsOf: repeatElement(nil, count: count - 1))
            }
        }
        for marker in source.matches(of: timestamp) {
            append(source[cursor..<marker.range.lowerBound])
            cursor = marker.range.upperBound
            if let minutes = Double(marker.1), let seconds = Double(marker.2) {
                let fraction = marker.3.flatMap { Double("0.\($0)") } ?? 0
                let value = minutes * 60 + seconds + fraction - offset
                time = value.isFinite ? value : nil
            }
        }
        append(source[cursor...])
        text = text.trimmingCharacters(in: .whitespaces)
        if words(in: text).count != timings.count {
            timings = Array(repeating: nil, count: words(in: text).count)
        }
        return (text, timings)
    }
}

struct LyricsClient {
    private struct Result: Decodable {
        let trackName: String?
        let artistName: String?
        let duration: Double?
        let instrumental: Bool
        let syncedLyrics: String?
        let plainLyrics: String?
    }

    private struct PlainLyricsResult: Decodable {
        let lyrics: String?
    }

    private struct CachedLyrics: Codable {
        let title: String
        let artist: String
        let lyrics: SongLyrics
    }

    func lyrics(for song: LocalSong, duration: TimeInterval, allowNetwork: Bool = true) async throws -> SongLyrics? {
        if let edited = LocalLyricFiles.load(for: song) { return edited }
        let cache = song.url.deletingLastPathComponent().appending(component: "Lyrics.json")
        let shouldCache = song.url.isFileURL && (song.browserDownloadID != nil || song.catalogTrack != nil)
        if shouldCache, let data = try? Data(contentsOf: cache) {
            let decoder = JSONDecoder()
            if let cached = try? decoder.decode(CachedLyrics.self, from: data) {
                if cached.title == song.title, cached.artist == song.artist { return cached.lyrics }
            } else if !song.hasEditedDetails, let legacy = try? decoder.decode(SongLyrics.self, from: data) {
                return legacy
            }
        }
        guard allowNetwork else { return nil }
        let lyrics = try await fetchLyrics(for: song, duration: duration)
        try Task.checkCancellation()
        if shouldCache, duration > 0, let lyrics,
           let data = try? JSONEncoder().encode(CachedLyrics(title: song.title, artist: song.artist, lyrics: lyrics)) {
            try? data.write(to: cache, options: .atomic)
        }
        return lyrics
    }

    private func fetchLyrics(for song: LocalSong, duration: TimeInterval) async throws -> SongLyrics? {
        let query = await TrackIdentity.read(song)
        try Task.checkCancellation()
        var primaryError: Error?
        do {
            if let lyrics = try await fetchLRCLIB(query, duration: duration) { return lyrics }
        } catch {
            try Task.checkCancellation()
            primaryError = error
        }
        if let lyrics = try await fetchLyricsOVH(query) { return lyrics }
        if let primaryError { throw primaryError }
        return nil
    }

    private func fetchLRCLIB(_ query: TrackIdentity, duration: TimeInterval) async throws -> SongLyrics? {
        let base = SongLyrics.Provider.lrclib.website.appending(path: "api/search")
        var endpoint = URLComponents(url: base, resolvingAgainstBaseURL: false)!
        endpoint.queryItems = [URLQueryItem(name: "track_name", value: query.title)]
        if let artist = query.artist {
            endpoint.queryItems?.append(URLQueryItem(name: "artist_name", value: artist))
        }
        endpoint.percentEncodedQuery = endpoint.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = endpoint.url else { return nil }
        guard let data = try await responseData(url, timeout: 12) else { return nil }
        let results = try JSONDecoder().decode([Result].self, from: data)
        let title = normalized(query.title)
        let artist = query.artist.map(normalized)
        let candidates = results.compactMap { result -> (result: Result, gap: Double, artist: String)? in
            guard !result.instrumental, let trackName = result.trackName,
                  normalized(trackName) == title else { return nil }
            let candidateArtist = result.artistName.map(normalized) ?? ""
            if let artist, candidateArtist != artist { return nil }
            if duration > 0, let length = result.duration, length > 0 {
                let gap = abs(length - duration)
                return gap <= 3 ? (result, gap, candidateArtist) : nil
            }
            return artist == nil ? nil : (result, .infinity, candidateArtist)
        }
        if artist == nil, Set(candidates.map { $0.artist }).count > 1 { return nil }

        var plainText: String?
        for candidate in candidates.sorted(by: { $0.gap < $1.gap }) {
            let result = candidate.result
            let lines = SongLyrics.parse(result.syncedLyrics ?? "")
            let text = result.plainLyrics?.trimmingCharacters(in: .whitespacesAndNewlines)
            if lines.contains(where: { !$0.text.isEmpty }), candidate.gap.isFinite {
                return SongLyrics(lines: lines, plainText: text, provider: .lrclib)
            }
            if plainText == nil {
                if let text, !text.isEmpty {
                    plainText = text
                } else if lines.contains(where: { !$0.text.isEmpty }) {
                    plainText = lines.map(\.text).joined(separator: "\n")
                }
            }
        }
        return plainText.map { SongLyrics(lines: [], plainText: $0, provider: .lrclib) }
    }

    private func fetchLyricsOVH(_ query: TrackIdentity) async throws -> SongLyrics? {
        guard let artist = query.artist, !artist.isEmpty, !query.title.isEmpty else { return nil }
        let pathCharacters = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/%"))
        guard let encodedArtist = artist.addingPercentEncoding(withAllowedCharacters: pathCharacters),
              let encodedTitle = query.title.addingPercentEncoding(withAllowedCharacters: pathCharacters),
              let url = URL(string: "https://api.lyrics.ovh/v1/\(encodedArtist)/\(encodedTitle)"),
              let data = try await responseData(url, timeout: 7) else { return nil }
        let result = try JSONDecoder().decode(PlainLyricsResult.self, from: data)
        guard var text = result.lyrics?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        if text.hasPrefix("Paroles de la chanson "), let lineEnd = text.firstIndex(where: \.isNewline) {
            text = String(text[text.index(after: lineEnd)...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !text.isEmpty else { return nil }
        return SongLyrics(lines: [], plainText: text, provider: .lyricsOVH)
    }

    private func responseData(_ url: URL, timeout: TimeInterval) async throws -> Data? {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setValue("Muuzy (https://github.com/renarsmb/Muuzy)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200 where data.count <= 256_000: return data
        case 404: return nil
        default: throw URLError(.badServerResponse)
        }
    }

    static func metadataValue(_ identifier: AVMetadataIdentifier, in metadata: [AVMetadataItem]) async -> String? {
        for item in AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: identifier) {
            if let value = try? await item.load(.stringValue) {
                let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { return text }
            }
        }
        return nil
    }

    private func normalized(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                      locale: Locale(identifier: "en_US_POSIX"))
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
    }
}
