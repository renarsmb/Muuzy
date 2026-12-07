import AVFoundation
import Combine
import Foundation

struct LocalSong: Identifiable {
    let url: URL
    let title: String
    let artist: String
    var isDemo = false
    var catalogTrack: CatalogTrack?
    var id: URL { url }
    var libraryKey: String {
        if let catalogTrack { return "catalog:" + catalogTrack.id }
        return isDemo ? "demo:midnight-loop" : "file:" + url.lastPathComponent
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
final class AudioLibrary: ObservableObject {
    @Published private(set) var songs: [LocalSong] = []
    @Published private(set) var selected: LocalSong?
    @Published private(set) var isPlaying = false
    @Published private(set) var time: TimeInterval = 0
    @Published private(set) var duration: TimeInterval = 0
    @Published var error: String?
    @Published private(set) var buffering = false
    @Published private(set) var downloading: Set<String> = []
    @Published private(set) var recentTracks: [RecentTrack] = []

    private static let historyKey = "muuzy.recentTracks"

    @Published private(set) var mixName: String?
    @Published private(set) var mixingInto: String?
    @Published private(set) var queuePosition: Int?
    @Published private(set) var queueCount = 0

    private struct QueueItem {
        let song: LocalSong
        let transition: MixTransition
    }

    private struct Fade {
        let incoming: MixDeck
        let beganAt: Double
        let duration: Double
        let curve: MixCurve
        let effect: MixEffect
    }

    private let engine = AVAudioEngine()
    private var player: MixDeck?
    private var queue: [QueueItem] = []
    private var fade: Fade?
    private var mixTicker: AnyCancellable?
    private var activeMixID: UUID?
    private var isPreview = false
    private var previewStop: Double?
    private var streamingPlayer: AVPlayer?
    private var streamCompletion: AnyCancellable?
    private var onlineQueue: [CatalogTrack] = []
    private var onlinePosition = 0

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.historyKey),
           let history = try? JSONDecoder().decode([RecentTrack].self, from: data) {
            recentTracks = history
        }
        reload()
        if let first = songs.first {
            load(first)
        }
    }

    var availableRecents: [RecentTrack] {
        let localKeys = Set(songs.map(\.libraryKey))
        return recentTracks.filter { $0.catalogTrack != nil || localKeys.contains($0.id) }
    }

    func playRecent(_ recent: RecentTrack) {
        if let local = songs.first(where: { $0.libraryKey == recent.id }) {
            play(local)
        } else if let track = recent.catalogTrack {
            playOpenTrack(track, queue: [track])
        }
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
        let folders = try FileManager.default.contentsOfDirectory(
            at: downloadFolder(), includingPropertiesForKeys: nil, options: .skipsHiddenFiles
        )
        return folders.compactMap { folder in
            guard let data = try? Data(contentsOf: folder.appending(path: "Track.json")),
                  let track = try? JSONDecoder().decode(CatalogTrack.self, from: data) else { return nil }
            let audio = folder.appending(component: "Audio." + track.mediaURL.pathExtension)
            guard FileManager.default.fileExists(atPath: audio.path) else { return nil }
            return LocalSong(url: audio, title: track.title, artist: track.artist, catalogTrack: track)
        }
    }

    func isDownloaded(_ track: CatalogTrack) -> Bool {
        songs.contains { $0.catalogTrack?.id == track.id }
    }

    func keepOffline(_ track: CatalogTrack) async throws {
        guard !isDownloaded(track), downloading.insert(track.id).inserted else { return }
        defer { downloading.remove(track.id) }
        let source = try await OpenMusicCatalog().download(track)
        let folder = try downloadFolder().appending(component: UUID().uuidString)
        let staged = folder.deletingLastPathComponent().appending(component: "." + folder.lastPathComponent)
        try FileManager.default.createDirectory(at: staged, withIntermediateDirectories: false)
        do {
            let audio = staged.appending(component: "Audio." + track.mediaURL.pathExtension)
            try FileManager.default.moveItem(at: source, to: audio)
            _ = try AVAudioFile(forReading: audio)
            try JSONEncoder().encode(track).write(to: staged.appending(path: "Track.json"), options: .atomic)
            try FileManager.default.moveItem(at: staged, to: folder)
            reload()
        } catch {
            try? FileManager.default.removeItem(at: staged)
            throw error
        }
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
            songs = (files + (try downloadedSongs())).sorted {
                $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
            if let demo = Bundle.main.url(forResource: "Midnight Loop", withExtension: "m4a") {
                songs.insert(LocalSong(url: demo, title: "Midnight Loop", artist: "Muuzy · Demo track", isDemo: true), at: 0)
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
            load(first)
        }
        if !failures.isEmpty {
            error = failures.joined(separator: "\n")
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
        let deck = try MixDeck(url: song.url, engine: engine)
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

    func play(_ song: LocalSong) {
        if streamingPlayer != nil || queuePosition != nil || selected?.id != song.id {
            guard load(song) else { return }
        }
        stopStream()
        clearMix()
        start()
    }

    func playOpenTrack(_ track: CatalogTrack, queue: [CatalogTrack]) {
        let tracks = queue.isEmpty ? [track] : queue
        guard let index = tracks.firstIndex(where: { $0.id == track.id }) else { return }
        do {
            try activateAudioSession()
        } catch {
            self.error = error.localizedDescription
            return
        }

        stopStream()
        clearMix()
        player?.disconnect()
        player = nil
        engine.stop()
        onlineQueue = tracks
        onlinePosition = index

        let item = AVPlayerItem(url: track.mediaURL)
        let stream = AVPlayer(playerItem: item)
        streamingPlayer = stream
        selected = LocalSong(url: track.mediaURL, title: track.title, artist: track.artist, catalogTrack: track)
        duration = 0
        time = 0
        isPlaying = true
        buffering = true
        streamCompletion = NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime, object: item)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, self.streamingPlayer?.currentItem === item else { return }
                if self.onlineQueue.indices.contains(self.onlinePosition + 1) {
                    self.playOpenTrack(self.onlineQueue[self.onlinePosition + 1], queue: self.onlineQueue)
                } else {
                    self.isPlaying = false
                    self.buffering = false
                    self.time = self.duration
                }
            }
        stream.play()
    }

    private func stopStream() {
        streamingPlayer?.pause()
        streamingPlayer = nil
        streamCompletion = nil
        onlineQueue = []
        buffering = false
    }

    func playMix(_ playlist: PlaylistMix, startingAt entry: UUID? = nil, preview: Bool = false) {
        let available = playlist.entries.compactMap { item in
            songs.first { $0.libraryKey == item.songKey }.map { (item, $0) }
        }
        guard !available.isEmpty else { return }
        let position = entry.flatMap { id in available.firstIndex { $0.0.id == id } } ?? 0
        let items: [QueueItem] = available.enumerated().map { index, item in
            let settings: MixTransition
            if index + 1 < available.count {
                let pair = PlaylistMix.Pair(outgoing: item.0.id, incoming: available[index + 1].0.id)
                settings = playlist.transitions[pair] ?? MixTransition()
            } else {
                settings = MixTransition()
            }
            return QueueItem(song: item.1, transition: settings)
        }
        guard load(items[position].song) else { return }
        stopStream()
        clearMix()
        queue = items
        queueCount = items.count
        queuePosition = position
        mixName = playlist.name
        activeMixID = playlist.id
        isPreview = preview
        if preview, let player {
            seek(to: max(transitionStart(for: player, settings: items[position].transition) - 3, 0))
        }
        mixTicker = Timer.publish(every: 1.0 / 30, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in self?.updateMix() }
        start()
    }

    func isPlayingMix(_ id: UUID) -> Bool { activeMixID == id }

    func endPreview(_ id: UUID) {
        guard isPreview, activeMixID == id else { return }
        player?.pause()
        clearMix()
        refresh()
    }

    private func clearMix() {
        cancelFade()
        mixTicker?.cancel()
        mixTicker = nil
        mixName = nil
        activeMixID = nil
        queuePosition = nil
        queueCount = 0
        queue = []
        isPreview = false
        previewStop = nil
    }

    private func cancelFade() {
        fade?.incoming.disconnect()
        fade = nil
        mixingInto = nil
        player?.volume = 1
        player?.applyHighPass(nil)
    }

    private func activateAudioSession() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback)
        try session.setActive(true)
    }

    private func start() {
        guard let player else { return }
        do {
            try activateAudioSession()
            if !engine.isRunning { try engine.start() }
            if time >= duration { seek(to: 0) }
            isPlaying = player.play()
            if isPlaying {
                if let fade, !fade.incoming.play() { cancelFade() }
            } else {
                error = "This audio file couldn’t start."
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    func togglePlayback() {
        if let stream = streamingPlayer {
            if stream.timeControlStatus != .paused || buffering {
                stream.pause()
                buffering = false
                isPlaying = false
            } else if stream.currentItem?.status == .failed,
                      onlineQueue.indices.contains(onlinePosition) {
                playOpenTrack(onlineQueue[onlinePosition], queue: onlineQueue)
            } else {
                if duration > 0, time >= duration - 0.05 { stream.seek(to: .zero) }
                stream.play()
                isPlaying = true
            }
            return
        }
        if player?.isPlaying == true {
            player?.pause()
            fade?.incoming.pause()
            refresh()
        } else {
            start()
        }
    }

    func seek(to position: TimeInterval) {
        if let stream = streamingPlayer {
            guard duration > 0 else { return }
            let target = min(max(position, 0), duration)
            stream.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                        toleranceBefore: .zero, toleranceAfter: .zero)
            time = target
            return
        }
        guard let player else { return }
        cancelFade()
        player.currentTime = min(max(position, 0), duration)
        time = player.currentTime
    }

    func step(by offset: Int) {
        if streamingPlayer != nil {
            let target = onlinePosition + offset
            if onlineQueue.indices.contains(target) {
                playOpenTrack(onlineQueue[target], queue: onlineQueue)
            }
            return
        }
        if let position = queuePosition {
            let next = position + offset
            if queue.indices.contains(next), load(queue[next].song) {
                cancelFade()
                queuePosition = next
                previewStop = nil
                start()
            }
            return
        }
        guard let index = songs.firstIndex(where: { $0.id == selected?.id }) else { return }
        play(songs[(index + offset + songs.count) % songs.count])
    }

    func refresh() {
        if let stream = streamingPlayer {
            let length = stream.currentItem?.duration.seconds ?? 0
            let head = stream.currentTime().seconds
            if length.isFinite, length > 0 { duration = length }
            if head.isFinite { time = head }
            if stream.currentItem?.status == .failed {
                if isPlaying || buffering {
                    self.error = "Couldn’t load this track from Internet Archive."
                    stream.pause()
                }
                buffering = false
                isPlaying = false
            } else {
                buffering = stream.timeControlStatus == .waitingToPlayAtSpecifiedRate
                isPlaying = stream.timeControlStatus != .paused
                if stream.timeControlStatus == .playing { rememberPlayback() }
            }
            return
        }
        guard let player else { return }
        if player.isPlaying || isPlaying { time = player.currentTime }
        isPlaying = player.isPlaying
        if isPlaying { rememberPlayback() }
    }

    private func transitionStart(for outgoing: MixDeck, settings: MixTransition) -> Double {
        // Leave time for very short tracks, even when the requested transition exceeds their length.
        let rate = Double(outgoing.rate)
        let tail = min(settings.trimmedTail, max(outgoing.duration - 0.25, 0))
        let available = outgoing.duration - tail
        let overlap = min(settings.overlap * rate, available * 0.7)
        return available - overlap
    }

    private func updateMix() {
        guard let player, player.isPlaying, let index = queuePosition else { return }
        if let stop = previewStop, player.currentTime >= stop {
            previewStop = nil
            player.pause()
            refresh()
            return
        }
        if let fade {
            let progress = (player.currentTime - fade.beganAt) / fade.duration
            if progress >= 1 {
                finishFade(after: index, fade: fade)
            } else {
                let volumes = fade.curve.volumes(at: progress)
                player.volume = volumes.outgoing
                fade.incoming.volume = volumes.incoming
                let filters = fade.effect.filters(at: progress)
                player.applyHighPass(filters.outgoing)
                fade.incoming.applyHighPass(filters.incoming)
            }
            return
        }

        guard queue.indices.contains(index + 1) else { return }
        let settings = queue[index].transition
        if player.currentTime >= transitionStart(for: player, settings: settings) {
            beginTransition(after: index, from: player)
        }
    }

    private func beginTransition(after index: Int, from outgoing: MixDeck) {
        let settings = queue[index].transition
        let song = queue[index + 1].song
        do {
            let incoming = try makePlayer(for: song)
            incoming.rate = settings.tempoRate
            incoming.currentTime = min(settings.cuePoint, max(incoming.duration - 0.25, 0))
            let remaining = (outgoing.duration - settings.trimmedTail - outgoing.currentTime)
                / Double(outgoing.rate)
            let incomingTime = (incoming.duration - incoming.currentTime) / Double(incoming.rate)
            let overlap = min(settings.overlap, remaining, incomingTime * 0.7)
            if overlap < 0.08 || !outgoing.isPlaying {
                promote(incoming, to: index + 1)
                start()
                return
            }
            incoming.volume = 0
            let effect = settings.automatic ? MixEffect.none : (settings.effect ?? .none)
            let initialFilters = effect.filters(at: 0)
            outgoing.applyHighPass(initialFilters.outgoing)
            incoming.applyHighPass(initialFilters.incoming)
            guard incoming.play() else {
                incoming.disconnect()
                clearMix()
                error = "Couldn’t start the next song in this mix."
                return
            }
            fade = Fade(incoming: incoming, beganAt: outgoing.currentTime,
                        duration: overlap * Double(outgoing.rate), curve: settings.envelope, effect: effect)
            mixingInto = song.title
        } catch {
            clearMix()
            self.error = error.localizedDescription
        }
    }

    private func finishFade(after index: Int, fade: Fade) {
        self.fade = nil
        promote(fade.incoming, to: index + 1)
    }

    private func promote(_ incoming: MixDeck, to index: Int) {
        incoming.volume = 1
        incoming.applyHighPass(nil)
        replacePlayer(incoming, song: queue[index].song)
        queuePosition = index
        mixingInto = nil
        if isPreview {
            previewStop = min(incoming.duration, incoming.currentTime + 4)
        }
    }

    private func playerDidFinish(_ finished: MixDeck) {
        guard player === finished else { return }
        if let index = queuePosition, queue.indices.contains(index + 1) {
            if let fade {
                finishFade(after: index, fade: fade)
            } else {
                beginTransition(after: index, from: finished)
            }
            return
        }
        cancelFade()
        isPlaying = false
        time = duration
    }
}
