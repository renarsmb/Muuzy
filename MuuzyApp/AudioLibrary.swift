import AVFoundation
import Combine
import Foundation
import UIKit

struct LocalSong: Identifiable {
    let url: URL
    var title: String
    var artist: String
    var album: String?
    var hasEditedDetails = false
    var catalogTrack: CatalogTrack?
    var browserDownloadID: UUID?
    var spotDLTrackID: String?
    var id: URL { url }
    var libraryKey: String {
        if let catalogTrack { return "catalog:" + catalogTrack.id }
        if let browserDownloadID { return "browser:" + browserDownloadID.uuidString }
        return "file:" + url.lastPathComponent
    }
}

struct RecentTrack: Identifiable, Codable {
    let id: String
    let title: String
    let artist: String
    let catalogTrack: CatalogTrack?

    init(_ song: LocalSong) {
        id = song.libraryKey
        title = song.title
        artist = song.artist
        catalogTrack = song.catalogTrack
    }
}

@MainActor
final class PlaybackPlayhead: ObservableObject {
    @Published fileprivate(set) var time: TimeInterval = 0
}

enum SoundProfile: String, CaseIterable, Identifiable {
    case flat = "Flat", bass = "Bass Boost", vocals = "Vocals", bright = "Bright", warm = "Warm", night = "Late Night"

    var id: Self { self }
    static let bands: [(label: String, frequency: Float)] = [
        ("80 Hz", 80), ("250 Hz", 250), ("1 kHz", 1_000), ("3 kHz", 3_000), ("8 kHz", 8_000)
    ]

    var gains: [Float] {
        switch self {
        case .flat: [0, 0, 0, 0, 0]
        case .bass: [6, 3, 0, 0, 0]
        case .vocals: [-3, -1, 2, 4, 1]
        case .bright: [0, -1, 0, 3, 5]
        case .warm: [3, 2, 0, -1, -3]
        case .night: [-5, -2, 1, 0, -4]
        }
    }

    static func restoreGains() -> [Float] {
        let saved = UserDefaults.standard.array(forKey: "muuzy.eqGains")?.compactMap { ($0 as? NSNumber)?.floatValue }
        guard let saved, saved.count == bands.count, saved.allSatisfy(\.isFinite) else { return SoundProfile.flat.gains }
        return saved.map { min(9, max(-9, $0)) }
    }
}

@MainActor
final class AudioLibrary: ObservableObject {
    static let shared = AudioLibrary()
    @Published var soundEQEnabled = UserDefaults.standard.object(forKey: "muuzy.eqEnabled") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(soundEQEnabled, forKey: "muuzy.eqEnabled")
            applySoundEQ()
        }
    }
    @Published private(set) var soundGains = SoundProfile.restoreGains() {
        didSet {
            UserDefaults.standard.set(soundGains, forKey: "muuzy.eqGains")
            applySoundEQ()
        }
    }

    func setSoundProfile(_ profile: SoundProfile) {
        soundGains = profile.gains
    }

    func setSoundGain(_ gain: Float, band: Int) {
        guard soundGains.indices.contains(band), gain.isFinite else { return }
        soundGains[band] = min(9, max(-9, gain))
    }

    private func applySoundEQ() {
        player?.applySoundEQ(soundGains, enabled: soundEQEnabled)
        fade?.incoming.applySoundEQ(soundGains, enabled: soundEQEnabled)
    }
    @Published private(set) var songs: [LocalSong] = []
    @Published private(set) var selected: LocalSong?
    @Published private(set) var trackStep = 0
    @Published private(set) var isPlaying = false
    let playhead = PlaybackPlayhead()
    private(set) var time: TimeInterval {
        get { playhead.time }
        set {
            if playhead.time != newValue { playhead.time = newValue }
        }
    }
    @Published private(set) var duration: TimeInterval = 0
    @Published var error: String?
    @Published private(set) var buffering = false
    @Published private(set) var downloading: Set<String> = []
    @Published private(set) var recentTracks: [RecentTrack] = []

    struct SongDetails: Codable {
        let title: String
        let artist: String
        let album: String?
    }

    private static let detailsKey = "muuzy.songDetails"
    private var songDetails = (UserDefaults.standard.data(forKey: AudioLibrary.detailsKey)
        .flatMap { try? JSONDecoder().decode([String: SongDetails].self, from: $0) }) ?? [:]
    @Published private(set) var lyricsRevision = 0

    func saveLyrics(_ lyrics: SongLyrics, for song: LocalSong) throws {
        try LocalLyricFiles.save(lyrics, for: song)
        lyricsRevision += 1
    }

    func editSong(_ song: LocalSong, title: String, artist: String, album: String) {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let performer = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let release = album.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let index = songs.firstIndex(where: { $0.id == song.id }) else { return }
        let details = SongDetails(title: name, artist: performer.isEmpty ? "Unknown artist" : performer,
                                  album: release.isEmpty ? nil : release)
        songDetails[song.libraryKey] = details
        persistSongDetails()
        let edited = applyingDetails(to: songs[index])
        songs[index] = edited
        songs.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        playbackQueue.updateSong(edited)
        queueBeforePreview?.updateSong(edited)
        if let position = recentTracks.firstIndex(where: { $0.id == song.libraryKey }) {
            recentTracks[position] = RecentTrack(edited)
            if let data = try? JSONEncoder().encode(recentTracks) {
                UserDefaults.standard.set(data, forKey: Self.historyKey)
            }
        }
        if selected?.id == edited.id {
            selected = edited
            publishNowPlaying()
            saveBookmark(force: true)
        }
        lyricsRevision += 1
    }

    private func persistSongDetails() {
        if let data = try? JSONEncoder().encode(songDetails) {
            UserDefaults.standard.set(data, forKey: Self.detailsKey)
        }
    }

    private func applyingDetails(to source: LocalSong) -> LocalSong {
        guard let details = songDetails[source.libraryKey] else { return source }
        var song = source
        song.title = details.title
        song.artist = details.artist
        song.album = details.album
        song.hasEditedDetails = true
        return song
    }

    struct DownloadNotice: Identifiable {
        var id = UUID()
        var saved = 0
        var failed = 0
        var completionIDs: Set<UUID> = []
    }

    @Published private(set) var downloadNotice: DownloadNotice?
    @Published private(set) var managerProgress: ManagerTransferProgress?
    @Published var offlineMode = UserDefaults.standard.bool(forKey: "muuzy.offlineMode") {
        didSet {
            UserDefaults.standard.set(offlineMode, forKey: "muuzy.offlineMode")
            if offlineMode { enforceOfflinePlayback() }
            publishNowPlaying()
        }
    }

    private struct PlaybackBookmark: Codable {
        let song: RecentTrack
        let position: TimeInterval
        let duration: TimeInterval
    }

    private static let bookmarkKey = "muuzy.playbackBookmark"
    private var lastBookmarkWrite = Date.distantPast
    private var restoringStreamPosition: TimeInterval?
    private var applyingStreamPosition = false

    private static let historyKey = "muuzy.recentTracks"

    @Published private(set) var mixName: String?
    @Published private(set) var mixingInto: String?
    private(set) var mixArtworkHandoff: URL?
    @Published private var playbackQueue = PlaybackQueue()
    @Published var repeatMode = RepeatMode(rawValue: UserDefaults.standard.string(forKey: "muuzy.repeat") ?? "") ?? .off {
        didSet {
            // Repeat Once is armed for the current song only.
            UserDefaults.standard.set(repeatMode == .once ? RepeatMode.off.rawValue : repeatMode.rawValue,
                                      forKey: "muuzy.repeat")
            if repeatMode == .once || repeatMode == .song { cancelFade() }
            publishNowPlaying()
        }
    }
    @Published var autoMix = UserDefaults.standard.bool(forKey: "muuzy.autoMix") {
        didSet {
            UserDefaults.standard.set(autoMix, forKey: "muuzy.autoMix")
            if autoMix, player?.isPlaying == true { startMixTicker() }
            if !autoMix, activeMixID == nil {
                cancelFade()
                mixTicker = nil
            }
        }
    }

    var queuePosition: Int? { playbackQueue.index }
    var currentQueueEntryID: UUID? { playbackQueue.current?.id }
    var queueCount: Int { playbackQueue.entries.count }
    var upNext: [PlaybackQueue.Entry] {
        playbackQueue.upcoming.filter { canPlay($0.song) }
    }

    var nextPlayableSong: LocalSong? {
        playbackQueue.upcoming.first { canPlay($0.song) }?.song
    }

    var mixArtworkTarget: LocalSong? {
        guard let fade, playbackQueue.entries.indices.contains(fade.destination) else { return nil }
        return resolvedSong(playbackQueue.entries[fade.destination].song)
    }

    var mixArtworkID: UUID? { fade?.id }

    var mixArtworkDuration: Double {
        guard let fade, let player else { return 0 }
        return fade.duration / max(0.01, Double(player.rate))
    }

    var mixArtworkProgress: Double {
        guard let fade, let player else { return 0 }
        return min(1, max(0, (player.currentTime - fade.beganAt) / fade.duration))
    }


    private struct Fade {
        let id = UUID()
        let incoming: MixDeck
        let destination: Int
        let beganAt: Double
        let duration: Double
        let settings: MixTransition
    }

    private let engine = AVAudioEngine()
    private var player: MixDeck?
    private var fade: Fade?
    private var blockedFade: PlaybackQueue.Entry.ID?
    private var mixTicker: AnyCancellable?
    private var progressTicker: AnyCancellable?
    private var activeMixID: UUID?
    private var mixTransitions: [PlaylistMix.Pair: MixTransition] = [:]
    private var mixDurations: [URL: Double] = [:]
    private var queueBeforePreview: PlaybackQueue?
    private var isPreview = false
    private var previewStop: Double?
    private var streamingPlayer: AVPlayer?
    private var streamObservers: Set<AnyCancellable> = []
    private var streamTimeObserver: Any?
    private var sessionObservers: Set<AnyCancellable> = []
    private var downloadObserver: AnyCancellable?
    private var finishedSinceLaunch: Set<String> = []
    private var managerRetryAfter: [String: Date] = [:]
    private var localDownloadsAwaitingReload: Set<String> = []
    private var downloadReload: Task<Void, Never>?

    private var failedEntries: Set<PlaybackQueue.Entry.ID> = []
    private var wantsPlayback = false
    private var interrupted = false
    private var publishesNowPlaying = false
    private lazy var systemPlayer = SystemNowPlaying(audio: self)

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.historyKey),
           let history = try? JSONDecoder().decode([RecentTrack].self, from: data) {
            recentTracks = history.filter { $0.id != "demo:midnight-loop" }
        }
        reload()
        if !restoreBookmark(), let first = songs.first {
            selectLocalContext(first, from: songs)
            load(first)
        }
        observeAudioSession()
        observeDownloads()
    }

    private func restoreBookmark() -> Bool {
        let saved = UserDefaults.standard.data(forKey: Self.bookmarkKey)
            .flatMap { try? JSONDecoder().decode(PlaybackBookmark.self, from: $0) }
        if let saved, restore(saved) { return true }

        // Older versions saved the last played song but had no playback bookmark.
        for recent in availableRecents where recent.id != saved?.song.id {
            if restore(PlaybackBookmark(song: recent, position: 0, duration: 0)) { return true }
        }
        return false
    }

    private func restore(_ bookmark: PlaybackBookmark) -> Bool {
        if let song = songs.first(where: { $0.libraryKey == bookmark.song.id }), load(song) {
            selectLocalContext(song, from: songs)
            seek(to: bookmark.position)
            return true
        }
        guard !offlineMode, let track = bookmark.song.catalogTrack else { return false }
        let song = catalogSong(track)
        selected = song
        duration = max(0, bookmark.duration)
        time = min(max(0, bookmark.position), duration)
        playbackQueue.setContext([.init(song: song)], at: 0)
        return true
    }

    private func saveBookmark(force: Bool = false) {
        guard !isPreview, let selected,
              force || Date().timeIntervalSince(lastBookmarkWrite) >= 2 else { return }
        let bookmark = PlaybackBookmark(song: RecentTrack(selected), position: time, duration: duration)
        if let data = try? JSONEncoder().encode(bookmark) {
            lastBookmarkWrite = Date()
            UserDefaults.standard.set(data, forKey: Self.bookmarkKey)
        }
    }

    var availableRecents: [RecentTrack] {
        let localKeys = Set(songs.map(\.libraryKey))
        return recentTracks.filter { localKeys.contains($0.id) || (!offlineMode && $0.catalogTrack != nil) }
    }

    func playRecent(_ recent: RecentTrack) {
        if let local = songs.first(where: { $0.libraryKey == recent.id }) {
            play(local)
        } else if let track = recent.catalogTrack {
            playOpenTrack(track, queue: [track])
        }
    }

    func songForRecentArtwork(_ recent: RecentTrack) -> LocalSong? {
        songs.first { $0.libraryKey == recent.id } ?? recent.catalogTrack.map(catalogSong)
    }

    private func rememberPlayback() {
        guard !isPreview, time >= 0.2, let selected,
              recentTracks.first?.id != selected.libraryKey else { return }
        var entries = recentTracks.filter { $0.id != selected.libraryKey }
        entries.insert(RecentTrack(selected), at: 0)
        recentTracks = Array(entries.prefix(20))
        if let data = try? JSONEncoder().encode(recentTracks) {
            UserDefaults.standard.set(data, forKey: Self.historyKey)
        }
    }

    private func songFolder() throws -> URL {
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true
        )
        let folder = support.appending(path: "Songs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func downloadFolder() throws -> URL {
        let folder = try songFolder().deletingLastPathComponent().appending(path: "OpenMusic")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func downloadedSongs() throws -> [LocalSong] {
        let roots = [try OfflineMusicFiles.folder(), try downloadFolder()]
        var seen = Set<String>()
        return roots.flatMap { root in
            let folders = (try? FileManager.default.contentsOfDirectory(
                at: root, includingPropertiesForKeys: nil, options: .skipsHiddenFiles
            )) ?? []
            return folders.compactMap { folder -> LocalSong? in
                if let data = try? Data(contentsOf: folder.appending(path: "BrowserTrack.json")),
                   let entry = try? JSONDecoder().decode(OfflineMusicFiles.BrowserTrack.self, from: data),
                   entry.filename == (entry.filename as NSString).lastPathComponent {
                    let song = entry.song(in: folder)
                    return FileManager.default.fileExists(atPath: song.url.path) && seen.insert(song.libraryKey).inserted ? song : nil
                }
                guard let data = try? Data(contentsOf: folder.appending(path: "Track.json")),
                      let track = try? JSONDecoder().decode(CatalogTrack.self, from: data) else { return nil }
                let audio = folder.appending(component: "Audio." + track.mediaURL.pathExtension)
                guard FileManager.default.fileExists(atPath: audio.path), seen.insert(track.id).inserted else { return nil }
                return LocalSong(url: audio, title: track.title, artist: track.artist, catalogTrack: track)
            }
        }
    }

    func isDownloaded(_ track: CatalogTrack) -> Bool {
        localCatalogSong(track) != nil
    }

    private func localCatalogSong(_ track: CatalogTrack) -> LocalSong? {
        songs.first { $0.catalogTrack?.id == track.id && FileManager.default.fileExists(atPath: $0.url.path) }
    }

    func keepOffline(_ track: CatalogTrack) {
        guard !isDownloaded(track), downloading.insert(track.id).inserted else { return }
        Task { [weak self] in
            let active = await OfflineMusicDownloads.shared.activeTrackIDs()
            guard let self, self.downloading.contains(track.id), !active.contains(track.id) else { return }
            if self.isDownloaded(track) {
                self.downloading.remove(track.id)
                return
            }
            do {
                try OfflineMusicDownloads.shared.start(track)
            } catch {
                self.downloadFinished(.init(trackID: track.id, title: track.title, succeeded: false))
            }
        }
    }

    func hasSpotDLSong(_ track: SpotDLSong) -> Bool {
        localDownloadsAwaitingReload.contains(track.id)
            || songs.contains { $0.spotDLTrackID == track.id && FileManager.default.fileExists(atPath: $0.url.path) }
    }

    func receiveFromManager(_ inbox: ManagerInbox, server: SpotDLConnection) async {
        guard !inbox.deliveries.isEmpty else {
            if managerProgress != nil { managerProgress = nil }
            return
        }
        let progress = ManagerTransferProgress(remaining: inbox.remaining,
                                               total: inbox.remaining.map { max($0, managerProgress?.total ?? 0) })
        if managerProgress != progress { managerProgress = progress }
        let active = await OfflineMusicDownloads.shared.activeTrackIDs()
        var availableSlots = max(0, 4 - active.count)
        let now = Date()
        managerRetryAfter = managerRetryAfter.filter { $0.value > now }
        for item in inbox.deliveries {
            guard !Task.isCancelled else { return }
            let job = SpotDLJob(server: server, clientID: "me-manager", song: item.song, deliveryID: item.id)
            if hasSpotDLSong(item.song) {
                try? await server.confirmExisting(job)
                continue
            }
            guard availableSlots > 0, managerRetryAfter[item.song.id] == nil, !active.contains(item.song.id),
                  downloading.insert(item.song.id).inserted else { continue }
            do {
                try OfflineMusicDownloads.shared.receive(item, job: job)
                availableSlots -= 1
            } catch {
                downloadFinished(.init(trackID: item.song.id, title: item.song.name, succeeded: false, retryable: true))
            }
        }
    }

    func queueSpotDL(_ songs: [SpotDLSong], server: SpotDLConnection) {
        let batch = songs.filter { !hasSpotDLSong($0) && downloading.insert($0.id).inserted }
        guard !batch.isEmpty else { return }
        Task {
            let clientID = UUID().uuidString
            do {
                try await server.connect(clientID: clientID)
            } catch {
                for song in batch { downloading.remove(song.id) }
                showDownloadNotice(succeeded: false, count: batch.count)
                return
            }
            let jobs = batch.map { SpotDLJob(server: server, clientID: clientID, song: $0) }
            for start in stride(from: 0, to: jobs.count, by: 250) {
                let transfers = Array(jobs[start..<min(start + 250, jobs.count)])
                // Older companions still accept downloads without the Commit page.
                try? await server.register(transfers, clientID: clientID)
                for job in transfers {
                    do {
                        try OfflineMusicDownloads.shared.start(job)
                    } catch {
                        OfflineMusicDownloads.shared.report(job, installed: false)
                        downloadFinished(.init(trackID: job.song.id, title: job.song.name, succeeded: false))
                    }
                }
            }
        }
    }

    private func showDownloadNotice(succeeded: Bool, count: Int = 1, completionID: UUID? = nil) {
        var notice = downloadNotice ?? DownloadNotice()
        if let completionID, !notice.completionIDs.insert(completionID).inserted { return }
        if succeeded { notice.saved += count }
        else { notice.failed += count }
        notice.id = UUID()
        downloadNotice = notice
    }

    func dismissDownloadNotice(_ id: DownloadNotice.ID) {
        guard let notice = downloadNotice, notice.id == id else { return }
        OfflineMusicDownloads.shared.dismissCompletions(notice.completionIDs)
        downloadNotice = nil
    }

    private func observeDownloads() {
        downloadObserver = NotificationCenter.default.publisher(for: OfflineMusicDownloads.didComplete)
            .sink { [weak self] notification in
                guard let result = notification.object as? OfflineMusicDownloads.Completion else { return }
                self?.downloadFinished(result)
            }
        for saved in OfflineMusicDownloads.shared.savedCompletions { downloadFinished(saved) }
        Task { [weak self] in
            let active = await OfflineMusicDownloads.shared.activeTrackIDs()
            guard let self else { return }
            self.downloading.formUnion(active.subtracting(self.finishedSinceLaunch))
        }
    }

    private func downloadFinished(_ result: OfflineMusicDownloads.Completion) {
        finishedSinceLaunch.insert(result.trackID)
        downloading.remove(result.trackID)
        if result.retryable == true {
            managerRetryAfter[result.trackID] = Date().addingTimeInterval(10)
            return
        }
        if result.succeeded { refreshLibraryAfterDownload(result.trackID) }
        showDownloadNotice(succeeded: result.succeeded, completionID: result.id)
    }

    private func refreshLibraryAfterDownload(_ trackID: String) {
        localDownloadsAwaitingReload.insert(trackID)
        guard downloadReload == nil else { return }
        downloadReload = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard let self else { return }
            self.reload()
            self.localDownloadsAwaitingReload.removeAll()
            self.downloadReload = nil
        }
    }

    func saveBrowserDownload(_ location: URL, suggestedName: String, finished: @escaping () -> Void) {
        Task {
            defer { finished() }
            do {
                let (song, duration) = try await OfflineMusicFiles.saveBrowserFile(location, suggestedName: suggestedName)
                reload()
                showDownloadNotice(succeeded: true)
                do {
                    _ = try await LyricsClient().lyrics(for: song, duration: duration, allowNetwork: !offlineMode)
                } catch {
                    try? await Task.sleep(for: .seconds(3))
                    _ = try? await LyricsClient().lyrics(for: song, duration: duration, allowNetwork: !offlineMode)
                }
            } catch {
                reportBrowserDownloadFailure(suggestedName)
            }
        }
    }

    func saveRenderedMix(_ url: URL, name: String) throws {
        _ = try OfflineMusicFiles.saveDownloadedFile(url, extension: "m4a", title: name, artist: "Muuzy Mix")
        reload()
        showDownloadNotice(succeeded: true)
    }

    func reportBrowserDownloadFailure(_: String) {
        showDownloadNotice(succeeded: false)
    }

    private func reload() {
        do {
            let imported = try FileManager.default.contentsOfDirectory(
                at: songFolder(), includingPropertiesForKeys: [.isRegularFileKey],
                options: .skipsHiddenFiles
            )
            .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            let files = imported.map {
                LocalSong(url: $0, title: $0.deletingPathExtension().lastPathComponent, artist: "Imported audio")
            }
            songs = (files + (try downloadedSongs())).map(applyingDetails).sorted {
                $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    func importAudio(_ urls: [URL]) {
        var failures: [String] = []
        for url in urls {
            do {
                try copyAudio(url)
            } catch {
                failures.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        reload()
        if selected == nil, let first = songs.first {
            selectLocalContext(first, from: songs)
            load(first)
        } else if let selected, selected.url.isFileURL, activeMixID == nil, !wantsPlayback,
                  !publishesNowPlaying {
            selectLocalContext(selected, from: songs)
        }
        if !failures.isEmpty {
            error = failures.joined(separator: "\n")
        }
    }

    func deleteSong(_ song: LocalSong) {
        guard song.url.isFileURL,
              songs.contains(where: { $0.id == song.id }) else { return }
        do {
            if song.catalogTrack != nil || song.browserDownloadID != nil {
                let roots = [try OfflineMusicFiles.folder(), try downloadFolder()]
                let folder = song.url.deletingLastPathComponent()
                guard roots.contains(where: { root in
                    root.resolvingSymlinksInPath().path == folder.resolvingSymlinksInPath().deletingLastPathComponent().path
                }) else { throw CocoaError(.fileWriteNoPermission) }
                try FileManager.default.removeItem(at: folder)
            } else {
                try FileManager.default.removeItem(at: song.url)
            }
            cancelFade()
            let key = song.libraryKey
            let wasSelected = selected?.libraryKey == key
            songDetails.removeValue(forKey: key)
            persistSongDetails()
            LocalLyricFiles.remove(for: song)
            playbackQueue.removeSong(key)
            queueBeforePreview?.removeSong(key)
            recentTracks.removeAll { $0.id == key }
            if let data = try? JSONEncoder().encode(recentTracks) {
                UserDefaults.standard.set(data, forKey: Self.historyKey)
            }
            reload()
            if wasSelected {
                let wasPlaying = wantsPlayback
                if let next = nextIndex() {
                    startEntry(at: next, playing: wasPlaying)
                } else {
                    pausePlayback()
                    stopStream()
                    player?.disconnect()
                    player = nil
                    selected = nil
                    time = 0
                    duration = 0
                    publishesNowPlaying = false
                    systemPlayer.clear()
                    UserDefaults.standard.removeObject(forKey: Self.bookmarkKey)
                    if let first = songs.first {
                        selectLocalContext(first, from: songs)
                        load(first)
                    }
                }
            }
            publishNowPlaying()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func copyAudio(_ source: URL) throws {
        let accessed = source.startAccessingSecurityScopedResource()
        defer { if accessed { source.stopAccessingSecurityScopedResource() } }

        let folder = try songFolder()
        let stem = source.deletingPathExtension().lastPathComponent
        var target = folder.appending(path: source.lastPathComponent)
        var suffix = 2
        while FileManager.default.fileExists(atPath: target.path) {
            target = folder.appending(path: "\(stem) \(suffix)")
            if !source.pathExtension.isEmpty {
                target.appendPathExtension(source.pathExtension)
            }
            suffix += 1
        }
        try FileManager.default.copyItem(at: source, to: target)
        do {
            _ = try AVAudioPlayer(contentsOf: target)
        } catch {
            try? FileManager.default.removeItem(at: target)
            throw error
        }
    }

    @discardableResult
    private func load(_ song: LocalSong) -> Bool {
        do {
            let nextPlayer = try makePlayer(for: song)
            replacePlayer(nextPlayer, song: song)
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    private func makePlayer(for song: LocalSong) throws -> MixDeck {
        let deck = try MixDeck(url: song.url, engine: engine, soundFrequencies: SoundProfile.bands.map { $0.frequency })
        deck.applySoundEQ(soundGains, enabled: soundEQEnabled)
        deck.onFinish = { [weak self] deck in self?.playerDidFinish(deck) }
        return deck
    }

    private func replacePlayer(_ newPlayer: MixDeck, song: LocalSong) {
        player?.disconnect()
        player = newPlayer
        selected = song
        duration = newPlayer.duration
        time = newPlayer.currentTime
        isPlaying = newPlayer.isPlaying
    }

    private func selectLocalContext(_ song: LocalSong, from source: [LocalSong]) {
        let list = source
        let entries = list.map { PlaybackQueue.Entry(song: $0) }
        if let start = list.firstIndex(where: { $0.id == song.id }) {
            playbackQueue.setContext(entries, at: start)
        } else {
            playbackQueue.setContext([.init(song: song)], at: 0)
        }
    }

    func play(_ song: LocalSong, in source: [LocalSong]? = nil) {
        if selected?.id == song.id, activeMixID == nil, !isPreview, source == nil {
            resumePlayback()
            return
        }
        clearMix()
        resetOneTimeRepeat()
        selectLocalContext(song, from: source ?? songs)
        failedEntries.removeAll()
        if let index = playbackQueue.index { startEntry(at: index, playing: true) }
    }

    func catalogSong(_ track: CatalogTrack) -> LocalSong {
        localCatalogSong(track)
            ?? LocalSong(url: track.mediaURL, title: track.title, artist: track.artist, catalogTrack: track)
    }

    private func resolvedSong(_ song: LocalSong) -> LocalSong {
        song.catalogTrack.map(catalogSong) ?? song
    }

    private func canPlay(_ song: LocalSong) -> Bool {
        !offlineMode || resolvedSong(song).url.isFileURL
    }

    private func enforceOfflinePlayback() {
        guard let selected, !selected.url.isFileURL else { return }
        let wasPlaying = wantsPlayback
        if let position = queuePosition, canPlay(selected) {
            let elapsed = restoringStreamPosition ?? streamingPlayer?.currentTime().seconds ?? time
            startEntry(at: position, playing: false)
            seek(to: elapsed)
            if wasPlaying { resumePlayback() }
        } else if let next = nextIndex() {
            resetOneTimeRepeat()
            startEntry(at: next, playing: wasPlaying)
        } else {
            stopStream()
            pausePlayback()
            if let local = songs.first, load(local) {
                selectLocalContext(local, from: songs)
            } else {
                self.selected = nil
                time = 0
                duration = 0
                publishesNowPlaying = false
                systemPlayer.clear()
            }
            saveBookmark(force: true)
        }
    }

    func playOpenTrack(_ track: CatalogTrack, queue: [CatalogTrack]) {
        let tracks = queue.isEmpty ? [track] : queue
        guard let index = tracks.firstIndex(where: { $0.id == track.id }),
              !offlineMode || isDownloaded(track) else { return }
        clearMix()
        resetOneTimeRepeat()
        playbackQueue.setContext(tracks.map { .init(song: catalogSong($0)) }, at: index)
        failedEntries.removeAll()
        startEntry(at: index, playing: true)
    }

    func enqueue(_ song: LocalSong, at placement: QueuePlacement) {
        cancelFade()
        playbackQueue.add(song, at: placement)
        publishNowPlaying()
    }

    func moveQueued(_ id: PlaybackQueue.Entry.ID, to placement: QueuePlacement) {
        cancelFade()
        playbackQueue.move(id, to: placement)
        publishNowPlaying()
    }

    func removeFromQueue(_ id: PlaybackQueue.Entry.ID) {
        cancelFade()
        playbackQueue.remove(id)
        failedEntries.remove(id)
        publishNowPlaying()
    }

    func playQueued(_ id: PlaybackQueue.Entry.ID) {
        guard let index = playbackQueue.upcoming.firstIndex(where: { $0.id == id }) else { return }
        resetOneTimeRepeat()
        failedEntries.remove(id)
        startEntry(at: index, playing: true)
    }

    func playMix(_ playlist: PlaylistMix, startingAt entry: UUID? = nil, preview: Bool = false) {
        let entries = playlist.entries.compactMap { item in
            songs.first { $0.libraryKey == item.songKey }.map {
                PlaybackQueue.Entry(id: item.id, song: $0)
            }
        }
        guard !entries.isEmpty else { return }
        let position = entry.flatMap { id in entries.firstIndex { $0.id == id } } ?? 0
        clearMix()
        failedEntries.removeAll()
        if preview {
            if queueBeforePreview == nil { queueBeforePreview = playbackQueue }
            playbackQueue = PlaybackQueue()
        } else {
            resetOneTimeRepeat()
        }
        playbackQueue.setContext(entries, at: position)
        mixName = playlist.name
        activeMixID = playlist.id
        mixTransitions = playlist.transitions
        isPreview = preview
        startEntry(at: position, playing: !preview)
        if preview {
            if let player, let next = nextIndex(), let settings = transition(from: position, to: next) {
                seek(to: max(transitionStart(for: player, settings: settings, destination: next) - 3, 0))
            }
            resumePlayback()
        }
    }

    func isPlayingMix(_ id: UUID) -> Bool { activeMixID == id }

    func endPreview(_ id: UUID) {
        guard isPreview, activeMixID == id else { return }
        pausePlayback()
        clearMix()
        if let song = playbackQueue.current?.song {
            if song.url.isFileURL {
                stopStream()
                load(song)
            } else {
                prepareStream(song)
            }
        }
        publishNowPlaying()
    }

    private func clearMix() {
        cancelFade()
        mixName = nil
        activeMixID = nil
        if !autoMix { mixTicker = nil }
        mixTransitions = [:]
        if let saved = queueBeforePreview {
            playbackQueue = saved
            queueBeforePreview = nil
        }
        isPreview = false
        previewStop = nil
    }

    private func startEntry(at start: Int, playing: Bool, transition: MixTransition? = nil) {
        mixArtworkHandoff = nil
        cancelFade()
        blockedFade = nil
        previewStop = nil
        var position: Int? = start
        while let index = position {
            let item = playbackQueue.entries[index]
            let song = resolvedSong(item.song)
            if offlineMode, !song.url.isFileURL {
                position = nextIndex(after: index)
                continue
            }
            if !song.url.isFileURL {
                prepareStream(song)
            } else if load(song) {
                stopStream()
                if let transition, index == start {
                    player?.rate = transition.tempoRate
                    seek(to: transition.incomingStart(in: duration))
                }
            } else {
                failedEntries.insert(item.id)
                position = nextIndex(after: index)
                continue
            }
            playbackQueue.select(index)
            if playing { resumePlayback() }
            else { pausePlayback() }
            saveBookmark(force: true)
            return
        }
        pausePlayback()
    }

    private func prepareStream(_ song: LocalSong, resumeAt position: TimeInterval = 0, knownDuration: TimeInterval = 0) {
        stopStream()
        player?.disconnect()
        player = nil
        engine.stop()
        mixTicker = nil
        progressTicker = nil

        let item = AVPlayerItem(url: song.url)
        let stream = AVPlayer(playerItem: item)
        streamingPlayer = stream
        selected = song
        duration = knownDuration
        time = position
        restoringStreamPosition = position > 0 ? position : nil
        isPlaying = false
        NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime, object: item)
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak item] _ in
                guard let self, let item, self.streamingPlayer?.currentItem === item else { return }
                self.playbackEnded()
            }
            .store(in: &streamObservers)
        NotificationCenter.default.publisher(for: .AVPlayerItemFailedToPlayToEndTime, object: item)
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak item] _ in
                guard let self, let item, self.streamingPlayer?.currentItem === item else { return }
                self.streamFailed()
            }
            .store(in: &streamObservers)
        item.publisher(for: \.status)
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak item] status in
                guard let self, let item, self.streamingPlayer?.currentItem === item else { return }
                if status == .failed { self.streamFailed() } else { self.refresh() }
            }
            .store(in: &streamObservers)
        stream.publisher(for: \.timeControlStatus)
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak stream] _ in
                guard let self, let stream, self.streamingPlayer === stream else { return }
                self.refresh()
                self.publishNowPlaying()
            }
            .store(in: &streamObservers)
        streamTimeObserver = stream.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main
        ) { [weak self, weak stream] _ in
            Task { @MainActor in
                guard let self, let stream, self.streamingPlayer === stream else { return }
                self.refresh()
            }
        }
    }

    private func stopStream() {
        if let token = streamTimeObserver { streamingPlayer?.removeTimeObserver(token) }
        streamTimeObserver = nil
        streamObservers.removeAll()
        streamingPlayer?.pause()
        streamingPlayer = nil
        buffering = false
        restoringStreamPosition = nil
        applyingStreamPosition = false
    }

    private func streamFailed() {
        guard let result = playbackQueue.current, failedEntries.insert(result.id).inserted else { return }
        if wantsPlayback, let next = nextIndex() {
            resetOneTimeRepeat()
            startEntry(at: next, playing: true)
        } else {
            pausePlayback()
            error = "Couldn’t load “\(result.song.title)” from Internet Archive."
        }
    }

    private func activateAudioSession() throws {
        let session = AVAudioSession.sharedInstance()
        if session.category != .playback {
            try session.setCategory(.playback, mode: .default)
        }
        try session.setActive(true)
    }

    func resumePlayback() {
        guard let selected else { return }
        if offlineMode, !selected.url.isFileURL {
            enforceOfflinePlayback()
            return
        }
        wantsPlayback = true
        guard !interrupted else { return }
        do {
            try activateAudioSession()
            if player == nil, streamingPlayer == nil, !selected.url.isFileURL {
                let position = time >= duration ? 0 : time
                prepareStream(selected, resumeAt: position, knownDuration: duration)
            }
            if let stream = streamingPlayer {
                if stream.currentItem?.status == .failed {
                    if let id = playbackQueue.current?.id { failedEntries.remove(id) }
                    prepareStream(selected)
                } else if duration > 0, time >= duration {
                    seek(to: 0)
                }
                buffering = true
                if restoringStreamPosition == nil { streamingPlayer?.play() }
                isPlaying = true
            } else if let player {
                if !engine.isRunning { try engine.start() }
                if player.currentTime >= duration { seek(to: 0) }
                guard player.play() else { throw PlaybackError.cannotStart }
                if let fade, !fade.incoming.play() { cancelFade() }
                isPlaying = true
                if autoMix || activeMixID != nil { startMixTicker() }
                if progressTicker == nil {
                    progressTicker = Timer.publish(every: 0.2, on: .main, in: .common)
                        .autoconnect()
                        .sink { [weak self] _ in self?.refresh() }
                }
            }
            publishesNowPlaying = true
            publishNowPlaying()
        } catch {
            pausePlayback()
            self.error = error.localizedDescription
        }
    }

    private enum PlaybackError: LocalizedError {
        case cannotStart

        var errorDescription: String? { "This audio file couldn’t start." }
    }

    func pausePlayback() {
        if let player, player.isPlaying { time = player.currentTime }
        if let stream = streamingPlayer, stream.timeControlStatus == .playing {
            let position = stream.currentTime().seconds
            if position.isFinite { time = position }
        }
        wantsPlayback = false
        streamingPlayer?.pause()
        player?.pause()
        fade?.incoming.pause()
        // Paused decks leave the engine rendering until its output is paused too.
        if engine.isRunning { engine.pause() }
        buffering = false
        isPlaying = false
        mixTicker = nil
        progressTicker = nil
        publishNowPlaying()
        saveBookmark(force: true)
    }

    func stopPlayback() {
        pausePlayback()
        seek(to: 0)
        publishesNowPlaying = false
        systemPlayer.clear()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func togglePlayback() {
        if wantsPlayback { pausePlayback() }
        else { resumePlayback() }
    }

    func seek(to position: TimeInterval) {
        guard position.isFinite, duration > 0 else { return }
        let target = min(max(position, 0), duration)
        if let stream = streamingPlayer {
            let restoring = restoringStreamPosition != nil
            restoringStreamPosition = nil
            applyingStreamPosition = false
            stream.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                        toleranceBefore: .zero, toleranceAfter: .zero) { [weak self, weak stream] finished in
                Task { @MainActor in
                    guard finished, let self, let stream, self.streamingPlayer === stream else { return }
                    if restoring, self.wantsPlayback, !self.interrupted { stream.play() }
                    self.refresh()
                    self.publishNowPlaying()
                }
            }
            time = target
        } else if let player {
            cancelFade()
            // AVAudioPlayerNode cannot schedule a segment starting at EOF.
            // Keep an active deck a sample before EOF so it can complete normally.
            player.currentTime = min(target, player.isPlaying ? max(duration - 0.001, 0) : duration)
            time = player.currentTime
        } else {
            time = target
        }
        publishNowPlaying()
        saveBookmark(force: true)
    }

    func step(by offset: Int, restartCurrent: Bool = true) {
        mixArtworkHandoff = nil
        if offset < 0, restartCurrent, time > 3 {
            trackStep -= 1
            seek(to: 0)
            return
        }
        guard let target = nextIndex(offset: offset, skippingFailed: false) else {
            if offset < 0 {
                trackStep -= 1
                seek(to: 0)
            }
            return
        }
        trackStep += offset
        resetOneTimeRepeat()
        failedEntries.remove(playbackQueue.entries[target].id)
        startEntry(at: target, playing: wantsPlayback || !publishesNowPlaying)
    }

    private func nextIndex(after index: Int? = nil, offset: Int = 1, skippingFailed: Bool = true) -> Int? {
        let wraps = !isPreview && repeatMode == .playlist
        var position = playbackQueue.position(after: offset, from: index, wraps: wraps)
        for _ in playbackQueue.entries {
            guard let candidate = position else { return nil }
            let entry = playbackQueue.entries[candidate]
            if canPlay(entry.song), !skippingFailed || !failedEntries.contains(entry.id) { return candidate }
            position = playbackQueue.position(after: offset, from: candidate, wraps: wraps)
        }
        return nil
    }

    private func resetOneTimeRepeat() {
        if !isPreview, repeatMode == .once { repeatMode = .off }
    }

    func refresh() {
        if let stream = streamingPlayer {
            let length = stream.currentItem?.duration.seconds ?? 0
            if let position = restoringStreamPosition {
                if stream.currentItem?.status == .readyToPlay, length.isFinite, length > 0 {
                    restoreStreamPosition(position, duration: length, stream: stream)
                }
                return
            }
            let head = stream.currentTime().seconds
            if head.isFinite, abs(time - head) > 0.01 { time = head }
            let waiting = wantsPlayback && stream.timeControlStatus == .waitingToPlayAtSpecifiedRate
            if buffering != waiting { buffering = waiting }
            if length.isFinite, length > 0, duration != length {
                duration = length
                publishNowPlaying()
            }
            if stream.timeControlStatus == .playing {
                rememberPlayback()
                saveBookmark()
            }
        } else if let player, player.isPlaying {
            time = player.currentTime
            rememberPlayback()
            saveBookmark()
        }
    }

    var lyricPlaybackTime: TimeInterval {
        guard isPlaying, !buffering else { return time }
        if let stream = streamingPlayer, stream.timeControlStatus == .playing {
            let position = stream.currentTime().seconds
            return position.isFinite ? position : time
        }
        if let player, player.isPlaying { return player.currentTime }
        return time
    }

    private func restoreStreamPosition(_ position: TimeInterval, duration: TimeInterval, stream: AVPlayer) {
        guard !applyingStreamPosition else { return }
        applyingStreamPosition = true
        self.duration = duration
        let target = position < duration ? position : 0
        stream.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero) { [weak self, weak stream] _ in
            Task { @MainActor in
                guard let self, let stream, self.streamingPlayer === stream, self.applyingStreamPosition else { return }
                self.applyingStreamPosition = false
                self.restoringStreamPosition = nil
                self.time = target
                if self.wantsPlayback, !self.interrupted { stream.play() }
                self.publishNowPlaying()
            }
        }
    }

    private func publishNowPlaying() {
        guard publishesNowPlaying, let song = selected else { return }
        let rate: Double
        if let stream = streamingPlayer {
            rate = wantsPlayback && !interrupted && stream.timeControlStatus == .playing ? Double(stream.rate) : 0
        } else {
            rate = wantsPlayback && !interrupted && player?.isPlaying == true ? Double(player?.rate ?? 1) : 0
        }
        systemPlayer.update(song: song, duration: duration, time: time, rate: rate,
                            hasPrevious: time > 0 || playbackQueue.index != nil, hasNext: nextIndex() != nil,
                            online: !offlineMode)
    }

    private func observeAudioSession() {
        let notifications = NotificationCenter.default
        notifications.publisher(for: UIApplication.willResignActiveNotification)
            .sink { [weak self] _ in
                self?.refresh()
                self?.saveBookmark(force: true)
            }
            .store(in: &sessionObservers)
        notifications.publisher(for: AVAudioSession.interruptionNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in self?.handleInterruption(notification) }
            .store(in: &sessionObservers)
        notifications.publisher(for: AVAudioSession.routeChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in
                let reason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
                if reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
                    self?.pausePlayback()
                }
            }
            .store(in: &sessionObservers)
        notifications.publisher(for: .AVAudioEngineConfigurationChange, object: engine)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, let player = self.player else { return }
                self.cancelFade()
                player.pause()
                player.currentTime = self.time
                if self.wantsPlayback, !self.interrupted { self.resumePlayback() }
            }
            .store(in: &sessionObservers)
    }

    private func handleInterruption(_ notification: Notification) {
        guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        switch type {
        case .began:
            interrupted = true
            let resume = wantsPlayback
            pausePlayback()
            wantsPlayback = resume
        case .ended:
            interrupted = false
            let options = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            if wantsPlayback, AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume) {
                resumePlayback()
            } else {
                pausePlayback()
            }
        @unknown default:
            break
        }
    }

    private func startMixTicker() {
        guard mixTicker == nil else { return }
        mixTicker = Timer.publish(every: 1.0 / 30, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in self?.updateMix() }
    }

    private func cancelFade() {
        fade?.incoming.disconnect()
        fade = nil
        if mixingInto != nil { mixingInto = nil }
        player?.volume = 1
        player?.applyMixTone()
    }

    private func transition(from index: Int, to destination: Int) -> MixTransition? {
        guard index != destination, resolvedSong(playbackQueue.entries[destination].song).url.isFileURL else { return nil }
        if activeMixID != nil, destination == index + 1 {
            let entries = playbackQueue.entries
            if entries[index].placement == nil, entries[destination].placement == nil {
                let pair = PlaylistMix.Pair(outgoing: entries[index].id, incoming: entries[destination].id)
                return mixTransitions[pair] ?? MixTransition()
            }
        }
        return autoMix && !isPreview ? MixTransition(automatic: false, duration: 4) : nil
    }

    private func transitionStart(for outgoing: MixDeck, settings: MixTransition, destination: Int) -> Double {
        let available = settings.outgoingEnd(in: outgoing.duration)
        let url = resolvedSong(playbackQueue.entries[destination].song).url
        let incomingDuration: Double
        if let cached = mixDurations[url] {
            incomingDuration = cached
        } else {
            let file = try? AVAudioFile(forReading: url)
            incomingDuration = file.map { Double($0.length) / $0.processingFormat.sampleRate } ?? .infinity
            mixDurations[url] = incomingDuration
        }
        let remainingIncoming = (incomingDuration - settings.incomingStart(in: incomingDuration)) / Double(settings.tempoRate)
        let overlap = settings.overlapLength(outgoing: available / Double(outgoing.rate), incoming: remainingIncoming)
        return available - overlap * Double(outgoing.rate)
    }

    private func updateMix() {
        guard wantsPlayback, !interrupted, let player, player.isPlaying, let index = queuePosition else { return }
        if let stop = previewStop, player.currentTime >= stop {
            previewStop = nil
            pausePlayback()
            return
        }
        if let fade {
            let progress = (player.currentTime - fade.beganAt) / fade.duration
            if progress >= 1 {
                finishFade(fade)
            } else {
                apply(fade.settings.automation(at: progress), outgoing: player, incoming: fade.incoming)
            }
            return
        }

        guard isPreview || (repeatMode != .once && repeatMode != .song),
              let destination = nextIndex(), blockedFade != playbackQueue.entries[destination].id,
              let settings = transition(from: index, to: destination),
              player.currentTime >= transitionStart(for: player, settings: settings, destination: destination) else { return }
        beginTransition(to: destination, from: player, settings: settings)
    }

    private func beginTransition(to index: Int, from outgoing: MixDeck, settings: MixTransition) {
        let entry = playbackQueue.entries[index]
        do {
            let incoming = try makePlayer(for: resolvedSong(entry.song))
            incoming.rate = settings.tempoRate
            incoming.currentTime = settings.incomingStart(in: incoming.duration)
            let remaining = (settings.outgoingEnd(in: outgoing.duration) - outgoing.currentTime)
                / Double(outgoing.rate)
            let incomingTime = (incoming.duration - incoming.currentTime) / Double(incoming.rate)
            let overlap = min(settings.overlap, remaining, incomingTime * 0.7)
            if overlap < 0.08 || !outgoing.isPlaying {
                guard incoming.play() else {
                    incoming.disconnect()
                    blockedFade = entry.id
                    return
                }
                promote(incoming, to: index)
                return
            }
            incoming.volume = 0
            guard incoming.play() else {
                incoming.disconnect()
                blockedFade = entry.id
                return
            }
            apply(settings.automation(at: 0), outgoing: outgoing, incoming: incoming)
            fade = Fade(incoming: incoming, destination: index, beganAt: outgoing.currentTime,
                        duration: overlap * Double(outgoing.rate), settings: settings)
            mixingInto = entry.song.title
        } catch {
            blockedFade = entry.id
        }
    }

    private func apply(_ automation: MixAutomation, outgoing: MixDeck, incoming: MixDeck) {
        outgoing.volume = min(automation.outgoingGain, 1)
        incoming.volume = min(automation.incomingGain, 1)
        outgoing.applyMixTone(automation.outgoingTone)
        incoming.applyMixTone(automation.incomingTone)
    }

    private func finishFade(_ fade: Fade) {
        mixArtworkHandoff = mixArtworkTarget?.id
        self.fade = nil
        promote(fade.incoming, to: fade.destination)
    }

    private func promote(_ incoming: MixDeck, to index: Int) {
        incoming.volume = 1
        incoming.applyMixTone()
        replacePlayer(incoming, song: resolvedSong(playbackQueue.entries[index].song))
        playbackQueue.select(index)
        blockedFade = nil
        mixingInto = nil
        if isPreview { previewStop = min(incoming.duration, incoming.currentTime + 4) }
        publishNowPlaying()
        saveBookmark(force: true)
    }

    private func playerDidFinish(_ finished: MixDeck) {
        guard player === finished else { return }
        playbackEnded()
    }

    private func playbackEnded() {
        guard wantsPlayback else { return }
        if let fade {
            finishFade(fade)
            return
        }
        time = duration
        if !isPreview, repeatMode == .song || repeatMode == .once {
            resetOneTimeRepeat()
            seek(to: 0)
            resumePlayback()
        } else if previewStop == nil, let index = queuePosition, let next = nextIndex() {
            let settings = transition(from: index, to: next)
            startEntry(at: next, playing: true, transition: settings)
            if isPreview { previewStop = min(duration, time + 4) }
        } else {
            pausePlayback()
        }
    }
}
