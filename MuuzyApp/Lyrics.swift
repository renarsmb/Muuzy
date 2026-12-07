import AVFoundation
import Foundation

struct SongLyrics {
    struct Line: Identifiable {
        let id: Int
        let start: TimeInterval
        let text: String
    }

    let lines: [Line]
    let plainText: String?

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
        return lines[lower - 1]
    }

    static func parse(_ lrc: String) -> [Line] {
        let timestamp = #/\[(\d+):([0-5]\d)(?:[.:](\d{1,3}))?\]/#
        let offsetTag = #/\[offset:([+-]?\d+)\]/#
        let offset = lrc.firstMatch(of: offsetTag).flatMap { Double($0.1) } ?? 0

        var cues: [TimeInterval: [String]] = [:]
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
            let text = rest.trimmingCharacters(in: .whitespaces)
            for time in times where cues[time]?.contains(text) != true {
                cues[time, default: []].append(text)
            }
        }

        return cues.keys.sorted().enumerated().map { index, time in
            let text = cues[time, default: []].filter { !$0.isEmpty }.joined(separator: "\n")
            return Line(id: index, start: time, text: text)
        }
    }
}

struct LyricsClient {
    private struct Result: Decodable {
        let trackName: String
        let artistName: String
        let duration: Double
        let instrumental: Bool
        let syncedLyrics: String?
        let plainLyrics: String?
    }

    private struct Query {
        let title: String
        let artist: String?
    }

    static let source = URL(string: "https://lrclib.net")!

    func lyrics(for song: LocalSong, duration: TimeInterval) async throws -> SongLyrics? {
        guard !song.isDemo else { return nil }
        let query = await query(for: song)
        try Task.checkCancellation()

        var endpoint = URLComponents(url: Self.source.appending(path: "api/search"), resolvingAgainstBaseURL: false)!
        endpoint.queryItems = [URLQueryItem(name: "track_name", value: query.title)]
        if let artist = query.artist {
            endpoint.queryItems?.append(URLQueryItem(name: "artist_name", value: artist))
        }
        endpoint.percentEncodedQuery = endpoint.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = endpoint.url else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.setValue("Muuzy (https://github.com/renarsmb/Muuzy)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }

        let results = try JSONDecoder().decode([Result].self, from: data)
        let title = normalized(query.title)
        let artist = query.artist.map(normalized)
        let candidates = results.filter { result in
            guard !result.instrumental, normalized(result.trackName) == title else { return false }
            if let artist, normalized(result.artistName) != artist { return false }
            if duration > 0 { return abs(result.duration - duration) <= 3 }
            return artist != nil
        }
        if artist == nil, Set(candidates.map { normalized($0.artistName) }).count > 1 { return nil }

        var plainText: String?
        for result in candidates.sorted(by: { abs($0.duration - duration) < abs($1.duration - duration) }) {
            let lines = SongLyrics.parse(result.syncedLyrics ?? "")
            let text = result.plainLyrics?.trimmingCharacters(in: .whitespacesAndNewlines)
            if lines.contains(where: { !$0.text.isEmpty }) {
                if duration > 0 { return SongLyrics(lines: lines, plainText: text) }
                if plainText == nil {
                    plainText = lines.map(\.text).joined(separator: "\n")
                }
            }
            if plainText == nil, let text, !text.isEmpty { plainText = text }
        }
        return plainText.map { SongLyrics(lines: [], plainText: $0) }
    }

    private func query(for song: LocalSong) async -> Query {
        if let catalog = song.catalogTrack {
            return Query(title: catalog.title, artist: catalog.artist)
        }
        let asset = AVURLAsset(url: song.url)
        let metadata = (try? await asset.load(.commonMetadata)) ?? []
        let title = await metadataValue(.commonIdentifierTitle, in: metadata)
        let artist = await metadataValue(.commonIdentifierArtist, in: metadata)
        let filename = song.title
        if let separator = filename.range(of: " - ") {
            let fallbackTitle = String(filename[separator.upperBound...]).trimmingCharacters(in: .whitespaces)
            let fallbackArtist = String(filename[..<separator.lowerBound]).trimmingCharacters(in: .whitespaces)
            if !fallbackTitle.isEmpty, !fallbackArtist.isEmpty {
                return Query(title: title ?? fallbackTitle, artist: artist ?? fallbackArtist)
            }
        }
        return Query(title: title ?? filename, artist: artist)
    }

    private func metadataValue(_ identifier: AVMetadataIdentifier, in metadata: [AVMetadataItem]) async -> String? {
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
