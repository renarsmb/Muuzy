import AVFoundation
import MediaPlayer
import UIKit

@MainActor
final class SystemNowPlaying {
    private var artworkKey: String?
    private var artwork: MPMediaItemArtwork?
    private var artworkTask: Task<Void, Never>?
    private var info: [String: Any] = [:]
    private var handlers: [(MPRemoteCommand, Any)] = []

    init(audio: AudioLibrary) {
        let center = MPRemoteCommandCenter.shared()
        register(center.playCommand) { _ in
            Task { @MainActor [weak audio] in audio?.resumePlayback() }
            return .success
        }
        register(center.pauseCommand) { _ in
            Task { @MainActor [weak audio] in audio?.pausePlayback() }
            return .success
        }
        register(center.togglePlayPauseCommand) { _ in
            Task { @MainActor [weak audio] in audio?.togglePlayback() }
            return .success
        }
        register(center.stopCommand) { _ in
            Task { @MainActor [weak audio] in audio?.stopPlayback() }
            return .success
        }
        register(center.previousTrackCommand) { _ in
            Task { @MainActor [weak audio] in audio?.step(by: -1) }
            return .success
        }
        register(center.nextTrackCommand) { _ in
            Task { @MainActor [weak audio] in audio?.step(by: 1) }
            return .success
        }
        register(center.changePlaybackPositionCommand) { event in
            guard let seconds = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime else {
                return .commandFailed
            }
            Task { @MainActor [weak audio] in audio?.seek(to: seconds) }
            return .success
        }
    }

    deinit {
        artworkTask?.cancel()
        for (command, handler) in handlers { command.removeTarget(handler) }
    }

    func update(song: LocalSong, duration: Double, time: Double, rate: Double,
                hasPrevious: Bool, hasNext: Bool, online: Bool) {
        let key = "\(song.id)|\(song.title)|\(song.artist)|\(song.album ?? "")|\(online)"
        if artworkKey != key {
            artworkKey = key
            artwork = nil
            artworkTask?.cancel()
            artworkTask = Task { [weak self] in
                let data = await AlbumArtwork.shared.data(for: song, online: online)
                guard let self, !Task.isCancelled, self.artworkKey == key,
                      let data, let image = UIImage(data: data) else { return }
                self.artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                self.info[MPMediaItemPropertyArtwork] = self.artwork
                MPNowPlayingInfoCenter.default().nowPlayingInfo = self.info
            }
        }

        info = [
            MPMediaItemPropertyTitle: song.title,
            MPMediaItemPropertyArtist: song.artist,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: time,
            MPNowPlayingInfoPropertyPlaybackRate: rate,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyExternalContentIdentifier: song.libraryKey
        ]
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        if let album = song.album ?? song.catalogTrack?.album { info[MPMediaItemPropertyAlbumTitle] = album }
        if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info

        let center = MPRemoteCommandCenter.shared()
        center.changePlaybackPositionCommand.isEnabled = duration > 0
        center.nextTrackCommand.isEnabled = hasNext
        center.previousTrackCommand.isEnabled = hasPrevious
    }

    func clear() {
        artworkTask?.cancel()
        artworkTask = nil
        artworkKey = nil
        artwork = nil
        info = [:]
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    private func register(_ command: MPRemoteCommand,
                          _ handler: @escaping (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus) {
        command.isEnabled = true
        handlers.append((command, command.addTarget(handler: handler)))
    }

}
