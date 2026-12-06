import AVFoundation
import Combine
import Foundation

struct LocalSong: Identifiable {
    let url: URL
    let title: String
    let artist: String
    var isDemo = false
    var id: URL { url }
    var libraryKey: String { isDemo ? "demo:midnight-loop" : "file:" + url.lastPathComponent }
}

@MainActor
final class AudioLibrary: ObservableObject {
    @Published private(set) var songs: [LocalSong] = []
    @Published private(set) var selected: LocalSong?
    @Published private(set) var isPlaying = false
    @Published private(set) var time: TimeInterval = 0
    @Published private(set) var duration: TimeInterval = 0
    @Published var error: String?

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

    init() {
        reload()
        if let first = songs.first {
            load(first)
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

    private func reload() {
        do {
            let imported = try FileManager.default.contentsOfDirectory(
                at: songFolder(), includingPropertiesForKeys: [.isRegularFileKey],
                options: .skipsHiddenFiles
            )
            .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            songs = imported.map {
                LocalSong(url: $0, title: $0.deletingPathExtension().lastPathComponent, artist: "Imported audio")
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
        if queuePosition != nil || selected?.id != song.id {
            guard load(song) else { return }
        }
        clearMix()
        start()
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

    private func start() {
        guard let player else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback)
            try session.setActive(true)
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
        if player?.isPlaying == true {
            player?.pause()
            fade?.incoming.pause()
            refresh()
        } else {
            start()
        }
    }

    func seek(to position: TimeInterval) {
        guard let player else { return }
        cancelFade()
        player.currentTime = min(max(position, 0), duration)
        time = player.currentTime
    }

    func step(by offset: Int) {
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
        guard let player else { return }
        if player.isPlaying || isPlaying { time = player.currentTime }
        isPlaying = player.isPlaying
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
