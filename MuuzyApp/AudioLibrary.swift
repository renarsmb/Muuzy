import AVFoundation
import Combine
import Foundation

struct LocalSong: Identifiable {
    let url: URL
    let title: String
    let artist: String
    var id: URL { url }
}

@MainActor
final class AudioLibrary: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var songs: [LocalSong] = []
    @Published private(set) var selected: LocalSong?
    @Published private(set) var isPlaying = false
    @Published private(set) var time: TimeInterval = 0
    @Published private(set) var duration: TimeInterval = 0
    @Published var error: String?

    private var player: AVAudioPlayer?

    override init() {
        super.init()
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
                songs.insert(LocalSong(url: demo, title: "Midnight Loop", artist: "Muuzy · Demo track"), at: 0)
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

    private func load(_ song: LocalSong) {
        do {
            let nextPlayer = try AVAudioPlayer(contentsOf: song.url)
            nextPlayer.delegate = self
            nextPlayer.prepareToPlay()
            player?.stop()
            player = nextPlayer
            selected = song
            duration = nextPlayer.duration
            time = 0
            isPlaying = false
        } catch {
            self.error = error.localizedDescription
        }
    }

    func play(_ song: LocalSong) {
        if selected?.id != song.id { load(song) }
        if selected?.id == song.id { start() }
    }

    private func start() {
        guard let player else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback)
            try session.setActive(true)
            if time >= duration { seek(to: 0) }
            isPlaying = player.play()
            if !isPlaying { error = "This audio file couldn’t start." }
        } catch {
            self.error = error.localizedDescription
        }
    }

    func togglePlayback() {
        if player?.isPlaying == true {
            player?.pause()
            refresh()
        } else {
            start()
        }
    }

    func seek(to position: TimeInterval) {
        guard let player else { return }
        player.currentTime = min(max(position, 0), duration)
        time = player.currentTime
    }

    func step(by offset: Int) {
        guard let index = songs.firstIndex(where: { $0.id == selected?.id }) else { return }
        play(songs[(index + offset + songs.count) % songs.count])
    }

    func refresh() {
        guard let player else { return }
        if player.isPlaying || isPlaying { time = player.currentTime }
        isPlaying = player.isPlaying
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let finishedPlayer = ObjectIdentifier(player)
        Task { @MainActor in
            guard let current = self.player,
                  ObjectIdentifier(current) == finishedPlayer,
                  !current.isPlaying else { return }
            self.isPlaying = false
            self.time = flag ? self.duration : current.currentTime
        }
    }
}
