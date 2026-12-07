import AVFoundation
import Foundation
import SwiftUI

enum OfflineMusicFiles {
    static func folder() throws -> URL {
        let folder = URL.documentsDirectory.appending(path: "Music", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    static func save(_ source: URL, track: CatalogTrack) throws {
        let files = FileManager.default
        let folder = try folder()
        let suffix = UUID().uuidString
        let destination = folder.appending(component: "\(safeFilename(track.title)) - \(suffix.prefix(8))")
        let staging = folder.appending(component: ".\(suffix)")
        let ext = track.mediaURL.pathExtension.lowercased()
        guard ["mp3", "m4a", "aac"].contains(ext) else { throw URLError(.cannotDecodeContentData) }
        try files.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: staging) }
        let audio = staging.appending(component: "Audio." + track.mediaURL.pathExtension)
        try files.moveItem(at: source, to: audio)
        _ = try AVAudioFile(forReading: audio)
        try files.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                                ofItemAtPath: audio.path)
        try JSONEncoder().encode(track).write(to: staging.appending(path: "Track.json"), options: .atomic)
        try files.moveItem(at: staging, to: destination)
    }

    struct BrowserTrack: Codable {
        let id: UUID
        let title: String
        let artist: String?
        let filename: String

        func song(in folder: URL) -> LocalSong {
            LocalSong(url: folder.appending(component: filename), title: title,
                      artist: artist ?? "Downloaded audio", browserDownloadID: id)
        }
    }

    static func saveBrowserFile(_ source: URL, suggestedName: String) async throws -> (LocalSong, TimeInterval) {
        let files = FileManager.default
        defer { try? files.removeItem(at: source) }
        let audioFile = try AVAudioFile(forReading: source)
        let duration = Double(audioFile.length) / audioFile.processingFormat.sampleRate
        guard duration.isFinite, duration > 0 else { throw URLError(.cannotDecodeContentData) }
        let rawName = (suggestedName as NSString).deletingPathExtension
        let cleanName = rawName.replacingOccurrences(
            of: #"(?i)^\s*(?:\[(?:ytmp3|spotidownloader)[^\]]*\]|(?:ytmp3|spotidownloader)(?:\.[a-z]+)?\s*[-_])\s*"#,
            with: "", options: .regularExpression
        ).replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = cleanName.range(of: " - ").map {
            [String(cleanName[..<$0.lowerBound]), String(cleanName[$0.upperBound...])]
        }
        let metadata = (try? await AVURLAsset(url: source).load(.commonMetadata)) ?? []
        let taggedTitle = await LyricsClient.metadataValue(.commonIdentifierTitle, in: metadata)
        let taggedArtist = await LyricsClient.metadataValue(.commonIdentifierArtist, in: metadata)
        let title = taggedTitle ?? parts?.last ?? (cleanName.isEmpty ? "Downloaded song" : cleanName)
        let artist = taggedArtist ?? parts?.first
        let id = UUID()
        let root = try folder()
        let directory = root.appending(component: "\(safeFilename(title)) - \(id.uuidString.prefix(8))")
        let staging = root.appending(component: ".\(id.uuidString)")
        try files.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: staging) }
        let filename = "\(safeFilename(title)).\(source.pathExtension)"
        let output = staging.appending(component: filename)
        try files.moveItem(at: source, to: output)
        try files.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                                ofItemAtPath: output.path)
        let entry = BrowserTrack(id: id, title: title, artist: artist, filename: filename)
        try JSONEncoder().encode(entry).write(to: staging.appending(path: "BrowserTrack.json"), options: .atomic)
        try files.moveItem(at: staging, to: directory)
        return (entry.song(in: directory), duration)
    }

    private static func safeFilename(_ title: String) -> String {
        let name = String(title.prefix(72))
            .components(separatedBy: CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/\\:")))
            .joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: ". ").union(.whitespacesAndNewlines))
        return name.isEmpty ? "Song" : name
    }

}

final class OfflineMusicDownloads: NSObject, URLSessionDownloadDelegate {
    static let identifier = "com.renarsmb.Muuzy.offline-downloads"
    static let shared = OfflineMusicDownloads()
    static let didComplete = Notification.Name("MuuzyOfflineMusicDownloadDidComplete")

    struct Completion: Codable {
        var id = UUID()
        let track: CatalogTrack
        let succeeded: Bool
    }

    private let completionKey = "muuzy.latestCatalogDownload"
    var savedCompletion: Completion? {
        guard let data = UserDefaults.standard.data(forKey: completionKey) else { return nil }
        return try? JSONDecoder().decode(Completion.self, from: data)
    }

    func dismissCompletion(_ id: UUID) {
        if savedCompletion?.id == id { UserDefaults.standard.removeObject(forKey: completionKey) }
    }

    // The delegate and app lifecycle callbacks are both delivered on the main queue.
    var backgroundCompletion: (() -> Void)?
    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.background(withIdentifier: Self.identifier)
        configuration.sessionSendsLaunchEvents = true
        configuration.isDiscretionary = false
        configuration.waitsForConnectivity = true
        return URLSession(configuration: configuration, delegate: self, delegateQueue: .main)
    }()

    func reconnect() { _ = session }

    func activeTrackIDs() async -> Set<String> {
        let tasks = await session.allTasks
        return Set(tasks.compactMap { track(for: $0)?.id })
    }

    func start(_ track: CatalogTrack) throws {
        let metadata = try JSONEncoder().encode(track).base64EncodedString()
        let task = session.downloadTask(with: track.mediaURL)
        task.taskDescription = metadata
        task.resume()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        guard let track = track(for: downloadTask) else { return }
        let succeeded: Bool
        do {
            guard let http = downloadTask.response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode) else { throw URLError(.badServerResponse) }
            try OfflineMusicFiles.save(location, track: track)
            succeeded = true
        } catch {
            succeeded = false
        }
        finish(track, succeeded: succeeded)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard error != nil, let track = track(for: task) else { return }
        finish(track, succeeded: false)
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        DispatchQueue.main.async {
            let handler = self.backgroundCompletion
            self.backgroundCompletion = nil
            handler?()
        }
    }

    private func track(for task: URLSessionTask) -> CatalogTrack? {
        guard let description = task.taskDescription, let data = Data(base64Encoded: description) else { return nil }
        return try? JSONDecoder().decode(CatalogTrack.self, from: data)
    }

    private func finish(_ track: CatalogTrack, succeeded: Bool) {
        let result = Completion(track: track, succeeded: succeeded)
        if let data = try? JSONEncoder().encode(result) {
            UserDefaults.standard.set(data, forKey: completionKey)
        }
        NotificationCenter.default.post(name: Self.didComplete, object: result)
    }
}

struct DownloadToast: ViewModifier {
    @ObservedObject var audio: AudioLibrary
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        let notice = audio.downloadNotice
        content
            .overlay(alignment: .top) {
                if let notice {
                    HStack(spacing: 10) {
                        Image(systemName: notice.succeeded ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                            .foregroundStyle(notice.succeeded ? Color.green : Color.orange)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(notice.succeeded ? "Saved for offline playback" : "Download failed")
                                .font(.subheadline.weight(.semibold))
                            Text(notice.title)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .padding(.horizontal, 15)
                    .padding(.vertical, 11)
                    .playerGlass(cornerRadius: 22)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .accessibilityElement(children: .combine)
                    .allowsHitTesting(false)
                }
            }
            .task(id: scenePhase == .active ? notice?.id : nil) {
                guard scenePhase == .active, let notice else { return }
                do {
                    try await Task.sleep(for: .seconds(4))
                    audio.dismissDownloadNotice(notice.id)
                } catch {}
            }
    }
}
