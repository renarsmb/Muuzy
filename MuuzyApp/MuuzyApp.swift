import AppIntents
import SwiftUI
import UIKit

@main
struct MuuzyApp: App {
    @UIApplicationDelegateAdaptor(MuuzyAppDelegate.self) private var delegate


    var body: some Scene {
        WindowGroup {
            MuuzyLaunchView()
        }
    }
}

private struct MuuzyLaunchView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showingIntro = true
    @State private var rotating = false

    var body: some View {
        ZStack {
            ContentView()
                .allowsHitTesting(!showingIntro)
                .accessibilityHidden(showingIntro)
            if showingIntro {
                ZStack {
                    PlayerGlassBackdrop()
                    VStack(spacing: 24) {
                        ZStack {
                            Circle().strokeBorder(.primary.opacity(0.13), lineWidth: 2)
                            Circle().trim(from: 0, to: 0.32)
                                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                                .rotationEffect(.degrees(rotating ? 270 : -90))
                            Image(systemName: "waveform")
                                .font(.system(size: 28, weight: .semibold))
                        }
                        .frame(width: 76, height: 76)
                        .accessibilityHidden(true)
                        Image("MuuzyWordmark")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 136)
                            .accessibilityLabel("Muuzy")
                    }
                }
                .ignoresSafeArea()
                .transition(.opacity)
                .zIndex(1)
            }
        }
        .task {
            guard showingIntro else { return }
            if !reduceMotion {
                withAnimation(.easeOut(duration: 0.65)) { rotating = true }
                do { try await Task.sleep(for: .milliseconds(650)) } catch { return }
            }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) { showingIntro = false }
        }
    }
}


final class MuuzyAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        guard identifier == OfflineMusicDownloads.identifier else {
            completionHandler()
            return
        }
        OfflineMusicDownloads.shared.backgroundCompletion = completionHandler
        OfflineMusicDownloads.shared.reconnect()
    }
}

struct MuuzyPlayIntent: AppIntent {
    static let title: LocalizedStringResource = "Play Muuzy"
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        let audio = AudioLibrary.shared
        if audio.selected != nil {
            audio.resumePlayback()
        } else if let first = audio.songs.first {
            audio.play(first)
        }
        return .result()
    }
}

struct MuuzyPauseIntent: AppIntent {
    static let title: LocalizedStringResource = "Pause Muuzy"
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        AudioLibrary.shared.pausePlayback()
        return .result()
    }
}

struct MuuzyNextIntent: AppIntent {
    static let title: LocalizedStringResource = "Next Track in Muuzy"
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        AudioLibrary.shared.step(by: 1)
        return .result()
    }
}

struct MuuzyPreviousIntent: AppIntent {
    static let title: LocalizedStringResource = "Previous Track in Muuzy"
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        AudioLibrary.shared.step(by: -1, restartCurrent: false)
        return .result()
    }
}

struct MuuzyPlaylistEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Muuzy Playlist"
    static let defaultQuery = MuuzyPlaylistQuery()

    let id: UUID
    let name: String

    init(_ playlist: PlaylistMix) {
        id = playlist.id
        name = playlist.name
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)")
    }
}

struct MuuzyPlaylistQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [UUID]) async throws -> [MuuzyPlaylistEntity] {
        let playlists = PlaylistMixStore.shared.playlists
        return identifiers.compactMap { id in
            playlists.first { $0.id == id }.map(MuuzyPlaylistEntity.init)
        }
    }

    @MainActor
    func entities(matching string: String) async throws -> [MuuzyPlaylistEntity] {
        let name = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return try await suggestedEntities() }
        let playlists = PlaylistMixStore.shared.playlists
        let exact = playlists.filter { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }
        let matches = exact.isEmpty ? playlists.filter { $0.name.localizedStandardContains(name) } : exact
        return matches.map(MuuzyPlaylistEntity.init)
    }

    @MainActor
    func suggestedEntities() async throws -> [MuuzyPlaylistEntity] {
        PlaylistMixStore.shared.playlists.map(MuuzyPlaylistEntity.init)
    }
}

struct MuuzyPlayPlaylistIntent: AppIntent {
    static let title: LocalizedStringResource = "Play a Muuzy Playlist"
    static let openAppWhenRun = true

    @Parameter(title: "Playlist") var playlist: MuuzyPlaylistEntity

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let saved = PlaylistMixStore.shared.playlists.first(where: { $0.id == playlist.id }) else {
            return .result(dialog: "That playlist is no longer in Muuzy.")
        }
        let audio = AudioLibrary.shared
        let songKeys = Set(audio.songs.map(\.libraryKey))
        guard saved.entries.contains(where: { songKeys.contains($0.songKey) }) else {
            return .result(dialog: "\(saved.name) has no playable songs.")
        }
        audio.playMix(saved)
        return .result(dialog: "Playing \(saved.name).")
    }
}

struct MuuzyShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: MuuzyPlayIntent(), phrases: ["Play music in \(.applicationName)"],
                    shortTitle: "Play", systemImageName: "play.fill")
        AppShortcut(intent: MuuzyPauseIntent(), phrases: ["Pause \(.applicationName)"],
                    shortTitle: "Pause", systemImageName: "pause.fill")
        AppShortcut(intent: MuuzyNextIntent(), phrases: ["Next track in \(.applicationName)"],
                    shortTitle: "Next Track", systemImageName: "forward.end.fill")
        AppShortcut(intent: MuuzyPreviousIntent(), phrases: ["Previous track in \(.applicationName)"],
                    shortTitle: "Previous Track", systemImageName: "backward.end.fill")
        AppShortcut(intent: MuuzyPlayPlaylistIntent(), phrases: ["Play \(\.$playlist) in \(.applicationName)"],
                    shortTitle: "Play Playlist", systemImageName: "music.note.list")
    }
}
