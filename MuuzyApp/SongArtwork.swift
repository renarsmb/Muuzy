import AVFoundation
import CryptoKit
import SwiftUI
import UIKit

struct ArtworkLookup: Hashable {
    let url: URL
    let title: String
    let artist: String
    let album: String?
    let online: Bool

    init(_ song: LocalSong, online: Bool) {
        url = song.url
        title = song.title
        artist = song.artist
        album = song.album
        self.online = online
    }

    var fileName: String {
        let data = Data([url.absoluteString, title, artist, album ?? ""].joined(separator: "\u{0}").utf8)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

actor AlbumArtwork {
    static let shared = AlbumArtwork()

    private struct StoreResults: Decodable {
        let results: [Recording]
    }

    private struct Recording: Decodable {
        let trackName: String?
        let artistName: String?
        let collectionName: String?
        let artworkUrl100: URL?
    }

    private var active: [ArtworkLookup: Task<Data?, Never>] = [:]

    func data(for song: LocalSong, online: Bool) async -> Data? {
        let key = ArtworkLookup(song, online: online)
        if let task = active[key] { return await task.value }
        let task = Task { await Self.load(song, key: key) }
        active[key] = task
        let image = await task.value
        active[key] = nil
        return image
    }

    private static func load(_ song: LocalSong, key: ArtworkLookup) async -> Data? {
        let directory = URL.cachesDirectory.appending(component: "AlbumArt")
        let cache = directory.appending(component: key.fileName)
        if let data = try? Data(contentsOf: cache), UIImage(data: data) != nil { return data }

        if song.url.isFileURL {
            let metadata = (try? await AVURLAsset(url: song.url).load(.commonMetadata)) ?? []
            if let item = AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: .commonIdentifierArtwork).first,
               let data = try? await item.load(.dataValue), UIImage(data: data) != nil {
                return store(data, at: cache)
            }
        }
        guard key.online else { return nil }

        let url: URL?
        if let track = song.catalogTrack {
            url = track.artworkURL
        } else {
            url = await search(for: await TrackIdentity.read(song))
        }
        guard let url, let data = await fetch(url), UIImage(data: data) != nil else { return nil }
        return store(data, at: cache)
    }

    private static func store(_ data: Data, at cache: URL) -> Data {
        try? FileManager.default.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: cache, options: .atomic)
        return data
    }

    private static func search(for identity: TrackIdentity) async -> URL? {
        guard let artist = identity.artist else { return nil }
        var endpoint = URLComponents(string: "https://itunes.apple.com/search")!
        endpoint.queryItems = [
            .init(name: "term", value: [identity.title, artist].joined(separator: " ")),
            .init(name: "entity", value: "song"), .init(name: "limit", value: "20")
        ]
        guard let url = endpoint.url, let data = await fetch(url),
              let hits = try? JSONDecoder().decode(StoreResults.self, from: data) else { return nil }
        let title = normalize(identity.title)
        let performer = normalize(artist)
        let matches = hits.results.filter {
            $0.trackName.map(normalize) == title && $0.artistName.map(normalize) == performer
        }
        let album = identity.album.map(normalize)
        let match = matches.first { album != nil && $0.collectionName.map(normalize) == album } ?? matches.first
        guard let art = match?.artworkUrl100, art.scheme == "https" else { return nil }
        return URL(string: art.absoluteString.replacingOccurrences(of: "100x100", with: "600x600")) ?? art
    }

    private static func fetch(_ url: URL) async -> Data? {
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.setValue("Muuzy", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 8_000_000 else { return nil }
        return data
    }

    private static func normalize(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
    }
}

struct TrackIdentity {
    let title: String
    let artist: String?
    let album: String?

    static func read(_ song: LocalSong) async -> TrackIdentity {
        let artistKnown = !["Imported audio", "Downloaded audio", "Unknown artist"].contains(song.artist)
        if song.hasEditedDetails || song.catalogTrack != nil || song.browserDownloadID != nil {
            return TrackIdentity(title: song.title, artist: artistKnown ? song.artist : nil,
                                 album: song.album ?? song.catalogTrack?.album)
        }
        let metadata = (try? await AVURLAsset(url: song.url).load(.commonMetadata)) ?? []
        let title = await LyricsClient.metadataValue(.commonIdentifierTitle, in: metadata)
        let performer = await LyricsClient.metadataValue(.commonIdentifierArtist, in: metadata)
        let album = await LyricsClient.metadataValue(.commonIdentifierAlbumName, in: metadata)
        let split = song.title.range(of: " - ")
        let filenameTitle = split.map { String(song.title[$0.upperBound...]) } ?? song.title
        let filenameArtist = split.map { String(song.title[..<$0.lowerBound]) }
        return TrackIdentity(title: title ?? filenameTitle, artist: performer ?? filenameArtist, album: album)
    }
}

struct SongArtwork<Placeholder: View>: View {
    let song: LocalSong
    let online: Bool
    @ViewBuilder let placeholder: () -> Placeholder
    @State private var displayed: (ArtworkLookup, UIImage)?

    var body: some View {
        let key = ArtworkLookup(song, online: online)
        Group {
            if let displayed, displayed.0 == key {
                Color.clear.overlay {
                    Image(uiImage: displayed.1).resizable().scaledToFill()
                }.clipped()
            } else {
                placeholder()
            }
        }
        .task(id: key) {
            let data = await AlbumArtwork.shared.data(for: song, online: online)
            guard !Task.isCancelled else { return }
            displayed = data.flatMap(UIImage.init(data:)).map { (key, $0) }
        }
        .accessibilityHidden(true)
    }
}
