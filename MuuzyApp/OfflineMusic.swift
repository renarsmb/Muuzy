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
        var album: String?
        var spotDLTrackID: String?

        func song(in folder: URL) -> LocalSong {
            LocalSong(url: folder.appending(component: filename), title: title,
                      artist: artist ?? "Downloaded audio", album: album,
                      browserDownloadID: id, spotDLTrackID: spotDLTrackID)
        }
    }

    static func saveBrowserFile(_ source: URL, suggestedName: String) async throws -> (LocalSong, TimeInterval) {
        let files = FileManager.default
        defer { try? files.removeItem(at: source) }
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
        let album = await LyricsClient.metadataValue(.commonIdentifierAlbumName, in: metadata)
        return try saveDownloadedFile(source, extension: source.pathExtension, title: title, artist: artist, album: album)
    }

    static func saveDownloadedFile(_ source: URL, extension ext: String, title: String, artist: String?,
                                   album: String? = nil, spotDLTrackID: String? = nil) throws -> (LocalSong, TimeInterval) {
        let files = FileManager.default
        let format = ext.lowercased()
        guard ["mp3", "m4a", "aac", "wav", "flac", "caf", "aiff", "aif"].contains(format) else {
            throw URLError(.cannotDecodeContentData)
        }
        let id = UUID()
        let root = try folder()
        let directory = root.appending(component: "\(safeFilename(title)) - \(id.uuidString.prefix(8))")
        let staging = root.appending(component: ".\(id.uuidString)")
        try files.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: staging) }
        let filename = "\(safeFilename(title)).\(format)"
        let output = staging.appending(component: filename)
        try files.moveItem(at: source, to: output)
        let audioFile = try AVAudioFile(forReading: output)
        let duration = Double(audioFile.length) / audioFile.processingFormat.sampleRate
        guard duration.isFinite, duration > 0 else { throw URLError(.cannotDecodeContentData) }
        try files.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                                ofItemAtPath: output.path)
        let entry = BrowserTrack(id: id, title: title, artist: artist, filename: filename,
                                 album: album, spotDLTrackID: spotDLTrackID)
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
        let trackID: String
        let title: String
        let succeeded: Bool
        var retryable: Bool? = nil
    }

    private enum Job: Codable {
        case catalog(CatalogTrack)
        case convert(SpotDLJob)
        case fetch(SpotDLJob, String)
        case receipt(SpotDLJob, Bool, Int)

        var trackID: String? {
            switch self {
            case .catalog(let track): track.id
            case .convert(let job), .fetch(let job, _): job.song.id
            case .receipt: nil
            }
        }

        var title: String {
            switch self {
            case .catalog(let track): track.title
            case .convert(let job), .fetch(let job, _), .receipt(let job, _, _): job.song.name
            }
        }

        var isManagerFile: Bool {
            if case .fetch(let transfer, _) = self { return transfer.deliveryID != nil }
            return false
        }
    }

    private let completionKey = "muuzy.downloadCompletions"
    var savedCompletions: [Completion] {
        guard let data = UserDefaults.standard.data(forKey: completionKey) else { return [] }
        return (try? JSONDecoder().decode([Completion].self, from: data)) ?? []
    }

    func dismissCompletions(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        storeCompletions(savedCompletions.filter { !ids.contains($0.id) })
    }

    private func storeCompletions(_ results: [Completion]) {
        if results.isEmpty { UserDefaults.standard.removeObject(forKey: completionKey) }
        else if let data = try? JSONEncoder().encode(results) { UserDefaults.standard.set(data, forKey: completionKey) }
    }

    // The delegate and app lifecycle callbacks are both delivered on the main queue.
    var backgroundCompletion: (() -> Void)?
    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.background(withIdentifier: Self.identifier)
        configuration.sessionSendsLaunchEvents = true
        configuration.isDiscretionary = false
        configuration.waitsForConnectivity = true
        configuration.httpMaximumConnectionsPerHost = 3
        return URLSession(configuration: configuration, delegate: self, delegateQueue: .main)
    }()

    func reconnect() { _ = session }

    func activeTrackIDs() async -> Set<String> {
        let tasks = await session.allTasks
        return Set(tasks.compactMap { job(for: $0)?.trackID })
    }

    func start(_ track: CatalogTrack) throws {
        try start(.catalog(track), request: URLRequest(url: track.mediaURL))
    }

    func start(_ job: SpotDLJob) throws {
        try start(.convert(job), request: job.server.prepare(job))
    }

    func receive(_ delivery: ManagerDelivery, job: SpotDLJob) throws {
        try start(.fetch(job, delivery.format), request: job.server.deliveredFile(delivery.id))
    }

    func report(_ job: SpotDLJob, installed: Bool, attempt: Int = 0) {
        guard let request = try? job.server.receipt(for: job, installed: installed) else { return }
        try? start(.receipt(job, installed, attempt), request: request)
    }

    private func start(_ job: Job, request: URLRequest) throws {
        let metadata = try JSONEncoder().encode(job).base64EncodedString()
        let task = session.downloadTask(with: request)
        task.taskDescription = metadata
        task.resume()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        guard let job = job(for: downloadTask) else { return }
        guard let http = downloadTask.response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            finish(job, succeeded: false, retryable: job.isManagerFile)
            return
        }
        do {
            switch job {
            case .catalog(let track):
                try OfflineMusicFiles.save(location, track: track)
            case .convert(let request):
                let data = try Data(contentsOf: location)
                let path = try JSONDecoder().decode(String.self, from: data)
                let extensionName = (path as NSString).pathExtension
                let media = try request.server.file(path, clientID: request.clientID)
                try start(.fetch(request, extensionName), request: media)
                return
            case .receipt:
                return
            case .fetch(let request, let extensionName):
                _ = try OfflineMusicFiles.saveDownloadedFile(location, extension: extensionName, title: request.song.name,
                                                             artist: request.song.artist, album: request.song.albumName,
                                                             spotDLTrackID: request.song.id)
            }
            finish(job, succeeded: true)
        } catch {
            finish(job, succeeded: false)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard error != nil, let job = job(for: task) else { return }
        if case .receipt(let transfer, let installed, let attempt) = job {
            if attempt < 2 { report(transfer, installed: installed, attempt: attempt + 1) }
        } else {
            finish(job, succeeded: false, retryable: job.isManagerFile)
        }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        DispatchQueue.main.async {
            let handler = self.backgroundCompletion
            self.backgroundCompletion = nil
            handler?()
        }
    }

    private func job(for task: URLSessionTask) -> Job? {
        guard let description = task.taskDescription, let data = Data(base64Encoded: description) else { return nil }
        if let job = try? JSONDecoder().decode(Job.self, from: data) { return job }
        return (try? JSONDecoder().decode(CatalogTrack.self, from: data)).map(Job.catalog)
    }

    private func finish(_ job: Job, succeeded: Bool, retryable: Bool = false) {
        guard let trackID = job.trackID else { return }
        switch job {
        case .convert(let transfer), .fetch(let transfer, _):
            if !retryable { report(transfer, installed: succeeded) }
        case .catalog, .receipt:
            break
        }
        let result = Completion(trackID: trackID, title: job.title, succeeded: succeeded, retryable: retryable)
        if !retryable { storeCompletions(Array((savedCompletions + [result]).suffix(100))) }
        NotificationCenter.default.post(name: Self.didComplete, object: result)
    }

}

struct ManagerTransferProgress: Equatable {
    let remaining: Int?
    let total: Int?
}

struct ManagerProgressLabel: View {
    let progress: ManagerTransferProgress

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Receiving songs from ME manager")
                .font(.subheadline.weight(.semibold))
            if let remaining = progress.remaining, let total = progress.total, total > 0 {
                ProgressView(value: Double(total - remaining), total: Double(total))
                Text("\(remaining) remaining")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct DownloadToast: ViewModifier {
    @ObservedObject var audio: AudioLibrary
    var showManagerProgress = false
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        let notice = audio.downloadNotice
        content
            .overlay(alignment: .top) {
                VStack(spacing: 8) {
                    if let notice {
                        HStack(spacing: 10) {
                            Image(systemName: notice.failed == 0 ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                                .foregroundStyle(notice.failed == 0 ? Color.green : Color.orange)
                            VStack(alignment: .leading, spacing: 3) {
                                if notice.saved > 0 {
                                    Text(notice.saved == 1 ? "1 song saved" : "\(notice.saved) songs saved")
                                        .font(.subheadline.weight(.semibold))
                                }
                                if notice.failed > 0 {
                                    Text(notice.failed == 1 ? "1 song couldn’t be saved" : "\(notice.failed) songs couldn’t be saved")
                                        .font(.subheadline)
                                }
                            }
                        }
                        .padding(.horizontal, 15)
                        .padding(.vertical, 11)
                        .playerGlass(cornerRadius: 22)
                        .accessibilityElement(children: .combine)
                    }
                    if showManagerProgress, let progress = audio.managerProgress {
                        ManagerProgressLabel(progress: progress)
                            .frame(maxWidth: 290, alignment: .leading)
                            .padding(12)
                            .playerGlass(cornerRadius: 18)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .allowsHitTesting(false)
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
