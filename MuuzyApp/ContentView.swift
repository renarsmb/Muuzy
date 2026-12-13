import AVKit
import Foundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

private enum PlayerControl: String, CaseIterable, Identifiable {
    case previous, playback, next

    var id: String { rawValue }

    func symbol(playing: Bool) -> String {
        switch self {
        case .previous: "backward.end.fill"
        case .playback: playing ? "pause.fill" : "play.fill"
        case .next: "forward.end.fill"
        }
    }

    func label(playing: Bool) -> String {
        switch self {
        case .previous: "Previous song"
        case .playback: playing ? "Pause" : "Play"
        case .next: "Next song"
        }
    }
}

struct ContentView: View {
    private enum Page: String, CaseIterable, Identifiable {
        case home = "Home"
        case library = "Library"
        case search = "Search"
        case profile = "Profile and Settings"

        var id: Self { self }

        func symbol(selected: Bool) -> String {
            switch self {
            case .home: selected ? "house.fill" : "house"
            case .library: selected ? "square.stack.fill" : "square.stack"
            case .search: "magnifyingglass"
            case .profile: selected ? "person.crop.circle.fill" : "person.crop.circle"
            }
        }
    }

    private struct BrowseGenre: Identifiable {
        let title: String
        let symbol: String
        let tint: Color
        var id: String { title }
    }

    private let genres = [
        BrowseGenre(title: "Electronic", symbol: "waveform.path", tint: Color(red: 0.27, green: 0.28, blue: 0.68)),
        BrowseGenre(title: "Jazz", symbol: "music.note", tint: Color(red: 0.48, green: 0.20, blue: 0.36)),
        BrowseGenre(title: "Hip Hop", symbol: "mic.fill", tint: Color(red: 0.40, green: 0.31, blue: 0.15)),
        BrowseGenre(title: "Rock", symbol: "guitars.fill", tint: Color(red: 0.48, green: 0.21, blue: 0.23)),
        BrowseGenre(title: "Classical", symbol: "pianokeys", tint: Color(red: 0.20, green: 0.33, blue: 0.49)),
        BrowseGenre(title: "Ambient", symbol: "sparkles", tint: Color(red: 0.14, green: 0.39, blue: 0.37))
    ]

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .title) private var wordmarkHeight = 39.0
    @StateObject private var audio = AudioLibrary()
    @StateObject private var playerLyrics = PlayerLyrics()
    @StateObject private var downloadBrowser = MusicDownloadBrowser()
    @StateObject private var mixStore = PlaylistMixStore()
    @Namespace private var playerTransition
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("muuzy.spotdl.address") private var managerAddress = ""
    @State private var managerStatus: ManagerConnectionStatus = .checking
    @AppStorage("muuzy.era") private var era: Era = .eighties
    @AppStorage("muuzy.theme") private var themeOverride = 0
    @AppStorage("muuzy.accent") private var accentName = "Era"
    @AppStorage("muuzy.playerStage") private var playerStage: PlayerStage = .cover
    @AppStorage("muuzy.mixArtworkEffect") private var mixArtworkEffect: MixArtworkEffect = .rotation
    @AppStorage("muuzy.shuffleMixArtwork") private var shuffleMixArtwork = false
    @State private var page: Page = .home
    @State private var showingPlayer = false
    @State private var showingLyrics = false
    @State private var showingQueue = false
    @State private var showingSongManagement = false
    @State private var showingSpotDL = false
    @State private var editingLyrics: LocalSong?
    @State private var showingDownloadBrowser = false
    @State private var stageArtwork: UIImage?
    @State private var coverTint: Color?
    private var playbackTint: Color { coverTint ?? accent }
    @State private var mixCoverCache: [ArtworkLookup: UIImage] = [:]
    @State private var shuffledMixEffect: MixArtworkEffect = .rotation
    @State private var previousStageArtwork: UIImage?
    @State private var artworkPosition: CGFloat = 0
    @State private var artworkStart: CGFloat = -1
    @State private var artworkDirection: CGFloat = 1
    @State private var displayedTrackStep = 0
    @State private var playerFooterHeight: CGFloat = 66
    @State private var playerBottomInset: CGFloat = 34
    @State private var searchQuery = ""
    @State private var showingDownloads = false
    @State private var downloadedSongQuery = ""
    @State private var showingStagePicker = false
    @State private var showingMixEffectPicker = false
    @State private var showingEraSettings = false
    @State private var showingChangelog = false
    @State private var showingSoundSettings = false
    @State private var importing = false
    @State private var libraryPath: [UUID] = []
    @State private var editingLibraryPlaylist = false
    @State private var seeking = false

    private struct Accent {
        let name: String
        let color: Color
    }

    private let accents: [Accent] = [
        Accent(name: "Lime", color: Color(red: 0.83, green: 1, blue: 0.40)),
        Accent(name: "Ice", color: Color(red: 0.46, green: 0.87, blue: 1)),
        Accent(name: "Coral", color: Color(red: 1, green: 0.54, blue: 0.64)),
        Accent(name: "Amber", color: Color(red: 1, green: 0.70, blue: 0.34))
    ]
    private var theme: Era { Era(rawValue: themeOverride) ?? era }
    private var accent: Color { accents.first { $0.name == accentName }?.color ?? theme.accent }
    private let ink = Color(red: 0.13, green: 0.10, blue: 0.22)
    private let paper = Color(red: 1, green: 0.97, blue: 0.89)
    private let lavender = Color(red: 0.81, green: 0.72, blue: 1)
    private let pink = Color(red: 1, green: 0.69, blue: 0.79)
    private var isDark: Bool { colorScheme == .dark }
    private var activeGlassTint: Color {
        accent.opacity(isDark ? 0.35 : 0.28)
    }
    @MainActor private func watchManager(_ server: SpotDLConnection) async {
        managerStatus = .checking
        while !Task.isCancelled {
            if server.paired {
                do {
                    let inbox = try await server.inbox()
                    try Task.checkCancellation()
                    managerStatus = .connected
                    await audio.receiveFromManager(inbox, server: server)
                } catch {
                    guard !Task.isCancelled else { return }
                    switch error as? SpotDLConnection.InboxFailure {
                    case .expiredPairing: managerStatus = .pairAgain
                    case .unsupported: managerStatus = .updateManager
                    case .invalidResponse: managerStatus = .invalidInbox
                    case nil: managerStatus = .unreachable
                    }
                }
            } else {
                managerStatus = .checking
            }
            try? await Task.sleep(for: .seconds(managerStatus == .connected || managerStatus == .checking ? 3 : 6))
        }
    }

    var body: some View {
        TabView(selection: $page) {
            ForEach(Page.allCases) { item in
                Tab(value: item) {
                    tabPage(item)
                } label: {
                    Image(systemName: item.symbol(selected: page == item))
                        .accessibilityLabel(Text(item.rawValue))
                }
            }
        }
        .tabBarMinimizeBehavior(.never)
        .tint(isDark ? accent : ink)
        .modifier(DownloadToast(audio: audio, showManagerProgress: managerStatus == .connected))
        .task(id: scenePhase == .active ? managerAddress : nil) {
            guard scenePhase == .active, let server = SpotDLConnection(managerAddress) else { return }
            await watchManager(server)
        }
        .onChange(of: downloadBrowser.downloadCount) { _, _ in showingDownloadBrowser = false }
        .sheet(isPresented: $showingDownloadBrowser) {
            MusicDownloadBrowserView(browser: downloadBrowser)
                .modifier(DownloadToast(audio: audio))
        }
        .onChange(of: audio.selected?.id) { _, _ in seeking = false }
        .sheet(isPresented: $showingStagePicker) { PlayerStagePicker(selection: $playerStage) }
        .sheet(isPresented: $showingMixEffectPicker) { mixEffectPicker }
        .fullScreenCover(isPresented: $showingPlayer, onDismiss: {
            seeking = false
            showingLyrics = false
            stageArtwork = nil
            coverTint = nil
            previousStageArtwork = nil
            mixCoverCache.removeAll()
        }) {
            if reduceMotion {
                playerOverlay
            } else {
                playerOverlay.navigationTransition(.zoom(sourceID: page, in: playerTransition))
            }
        }
        .sheet(isPresented: $showingSongManagement) { ManageSongsView(audio: audio) }
        .sheet(isPresented: $showingSpotDL) { SpotDLView(audio: audio, managerStatus: $managerStatus) }
        .sheet(isPresented: $showingEraSettings) { eraSettings }
        .sheet(isPresented: $showingChangelog) { changelog }
        .sheet(isPresented: $showingSoundSettings) { soundSettings }
        .sheet(isPresented: $showingDownloads, onDismiss: { downloadedSongQuery = "" }) {
            downloadedSongs
        }
        .alert("Audio Error", isPresented: Binding(
            get: { audio.error != nil },
            set: { if !$0 { audio.error = nil } }
        )) {
            Button("OK", role: .cancel) { audio.error = nil }
        } message: {
            Text(audio.error ?? "")
        }
    }

    private var pageBackground: some View {
        PlayerGlassBackdrop(accent: accent)
    }

    private var header: some View {
        HStack {
            Image("MuuzyWordmark")
                .resizable()
                .scaledToFit()
                .frame(height: min(wordmarkHeight, 56))
                .accessibilityLabel("Muuzy")
                .accessibilityAddTraits(.isHeader)
            Spacer()
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 8)
    }

    private func nowPlayingPill(for tab: Page) -> some View {
        HStack(spacing: 10) {
            Button {
                showingPlayer = true
            } label: {
                HStack(spacing: 9) {
                    Group {
                        if let song = audio.selected {
                            SongArtwork(song: song, online: false) {
                                Image(systemName: "music.note").font(.footnote.weight(.semibold))
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .background(accent.opacity(0.30))
                            }
                        } else {
                            Image(systemName: "music.note").font(.footnote.weight(.semibold))
                        }
                    }
                    .frame(width: 34, height: 34)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(audio.selected?.title ?? "Now Playing")
                            .font(.subheadline.weight(.bold))
                            .lineLimit(1)
                        if let artist = audio.selected?.artist {
                            Text(artist)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the full player")
            Button {
                audio.togglePlayback()
            } label: {
                Image(systemName: audio.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 17, weight: .bold))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(audio.isPlaying ? "Pause" : "Play")
            .disabled(audio.selected == nil)
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .padding(.vertical, 4)
        .playerGlass(cornerRadius: 26, tint: lavender.opacity(0.13))
        .matchedTransitionSource(id: tab, in: playerTransition) {
            $0.clipShape(RoundedRectangle(cornerRadius: 26))
        }
        .highPriorityGesture(
            DragGesture(minimumDistance: 12).onEnded(handlePillSwipe)
        )
        .accessibilityActions {
            if audio.selected != nil {
                Button("Previous Track") { audio.step(by: -1, restartCurrent: false) }
                Button("Next Track") { audio.step(by: 1) }
            }
        }
        .frame(maxWidth: 560)
        .padding(.horizontal, 16)
        .padding(.bottom, 7)
    }

    private func tabPage(_ item: Page) -> some View {
        VStack(spacing: 0) {
            if item != .library { header }
            switch item {
            case .library:
                library
            case .search:
                search
            case .home, .profile:
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        if item == .home { home } else { profile }
                    }
                    .frame(maxWidth: 560)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 16)
                    .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if item != .profile && !(item == .library && editingLibraryPlaylist) {
                nowPlayingPill(for: item)
            }
        }
        .background { pageBackground.ignoresSafeArea() }
    }

    private func handlePillSwipe(_ drag: DragGesture.Value) {
        let x = drag.translation.width
        let y = drag.translation.height
        if abs(x) >= abs(y) {
            if audio.selected != nil,
               abs(x) >= 34 || (abs(x) > 16 && abs(drag.predictedEndTranslation.width) >= 64) {
                audio.step(by: x < 0 ? 1 : -1, restartCurrent: false)
            }
        } else if y < -12, -y > abs(x) * 1.25,
                  y <= -28 || drag.predictedEndTranslation.height <= -42 {
            showingPlayer = true
        }
    }

    private struct PlayerArtworkRequest: Hashable {
        let lookup: ArtworkLookup?
        let trackStep: Int
    }

    private var slidingArtwork: PlayerArtworkSlide {
        if let song = audio.selected, audio.mixArtworkHandoff == song.id,
           let image = mixCoverCache[ArtworkLookup(song, online: !audio.offlineMode)] {
            return PlayerArtworkSlide(image: image, previous: nil, position: 1, start: 0, direction: 1)
        }
        return PlayerArtworkSlide(image: stageArtwork, previous: previousStageArtwork, position: artworkPosition,
                                  start: artworkStart, direction: artworkDirection)
    }

    private var mixingArtwork: PlayerMixArtwork? {
        guard let next = audio.mixArtworkTarget, let id = audio.mixArtworkID else { return nil }
        let incoming = mixCoverCache[ArtworkLookup(next, online: !audio.offlineMode)]
        return PlayerMixArtwork(outgoing: slidingArtwork.image, incoming: incoming, playing: audio.isPlaying,
                               spacious: playerStage == .immersive,
                               effect: shuffleMixArtwork ? shuffledMixEffect : mixArtworkEffect,
                               mixID: id, duration: audio.mixArtworkDuration) {
            audio.mixArtworkProgress
        }
    }

    private var home: some View {
        Group {
        if !audio.offlineMode {
            SpotifyFeatures()
            OpenCatalogView(audio: audio, query: "", popularPreview: true)
        }

        if !audio.availableRecents.isEmpty {
            VStack(alignment: .leading, spacing: 9) {
                Text("Recently played")
                    .font(.system(.title2, design: .rounded, weight: .black))
                    .accessibilityAddTraits(.isHeader)
                ForEach(audio.availableRecents.prefix(5)) { track in
                    Button {
                        audio.playRecent(track)
                    } label: {
                        songRow(track.title, detail: track.artist, icon: "play.fill",
                                artwork: audio.songForRecentArtwork(track))
                    }
                    .buttonStyle(.plain)
                }
            }
        }

        Button("Explore more music", systemImage: "magnifyingglass") {
            searchQuery = ""
            page = .search
        }
        .buttonStyle(PlayerGlassButtonStyle())
        }
    }

    private func discoveryShortcut(_ title: String, symbol: String, color: Color,
                                   action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(ink)
                    .frame(width: 35, height: 35)
                    .background(color, in: RoundedRectangle(cornerRadius: 9))
                    .accessibilityHidden(true)
                Text(title)
                    .font(.subheadline.weight(.bold))
                    .lineLimit(2)
                Spacer(minLength: 0)
            }
            .padding(7)
            .frame(maxWidth: .infinity, minHeight: 49, alignment: .leading)
            .contentShape(Rectangle())
            .playerGlass(cornerRadius: 16, interactive: true, tint: color.opacity(0.13))
        }
        .buttonStyle(.plain)
    }

    private var playerOverlay: some View {
        let lookup = PlayerLyrics.Lookup(songID: audio.selected?.id, hasDuration: audio.duration > 0,
                                         allowNetwork: !audio.offlineMode, attempt: playerLyrics.attempt,
                                         revision: audio.lyricsRevision)
        let song = audio.selected
        let online = !audio.offlineMode
        let artworkRequest = PlayerArtworkRequest(lookup: song.map { ArtworkLookup($0, online: online) },
                                                  trackStep: audio.trackStep)
        let nextSong = audio.mixArtworkTarget ?? audio.nextPlayableSong
        let nextLookup = nextSong.map { ArtworkLookup($0, online: online) }
        return VStack(spacing: 5) {
            ZStack {
                Capsule()
                    .fill(.white.opacity(0.35))
                    .frame(width: 34, height: 5)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .accessibilityHidden(true)
                HStack {
                    Button {
                        showingPlayer = false
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.subheadline.weight(.bold))
                            .frame(width: 44, height: 44)
                            .playerGlass(cornerRadius: 22, interactive: true, tint: playbackTint.opacity(0.38))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close Now Playing")

                    Spacer()

                    PlayerRoutePicker(routeTint: playbackTint)
                        .frame(width: 44, height: 44)
                        .playerGlass(cornerRadius: 22, interactive: true, tint: playbackTint.opacity(0.38))
                        .accessibilityLabel("AirPlay")
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 5)
            .contentShape(Rectangle())
            .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { value in
                if value.translation.height > 55, abs(value.translation.width) < value.translation.height {
                    showingPlayer = false
                }
            })

            ZStack {
                if showingLyrics, let song {
                    VStack(spacing: 5) {
                        Button("Edit Lyrics", systemImage: "square.and.pencil") { editingLyrics = song }
                            .buttonStyle(PlayerGlassButtonStyle(tint: playbackTint.opacity(0.38)))
                        LyricsView(audio: audio, playhead: audio.playhead, lyrics: playerLyrics, song: song, tint: accent)
                            .id(song.id)
                            .frame(maxWidth: 560, maxHeight: .infinity)
                            .padding(.horizontal, 22)
                            .padding(.top, 8)
                            .frame(maxWidth: .infinity)

                        transportControls
                            .padding(.horizontal, 22)
                            .padding(.bottom, playerFooterHeight + 24)
                    }
                    .transition(.opacity.combined(with: .offset(y: 13)))
                    .zIndex(1)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            playerPage
                        }
                        .frame(maxWidth: 560)
                        .padding(.horizontal, 20)
                        .padding(.top, 5)
                        .frame(maxWidth: .infinity)
                    }
                    .contentMargins(.bottom, playerFooterHeight + 14, for: .scrollContent)
                    .scrollIndicators(.hidden)
                    .scrollBounceBehavior(.always)
                    .onScrollPhaseChange { oldPhase, newPhase, context in
                        let top = context.geometry.contentOffset.y + context.geometry.contentInsets.top
                        if oldPhase == .interacting, newPhase != .interacting, top < -45, !seeking, !showingLyrics {
                            showingPlayer = false
                        }
                    }
                    .transition(.opacity.combined(with: .offset(y: -13)))
                }
            }
            .clipped()
        }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { playerBottomInset = $0 }
        .overlay(alignment: .bottom) {
            HStack(spacing: 12) {
                Menu {
                    Picker("Repeat", selection: $audio.repeatMode) {
                        ForEach(RepeatMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                } label: {
                    Image(systemName: audio.repeatMode.symbol)
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .playerGlass(cornerRadius: 22, interactive: true,
                                     tint: playbackTint.opacity(audio.repeatMode == .off ? 0.34 : 0.62))
                }
                .accessibilityLabel("Repeat")
                .accessibilityValue(audio.repeatMode.rawValue)

                Button {
                    setShowingLyrics(!showingLyrics)
                } label: {
                    Label(showingLyrics ? "Player" : "Lyrics",
                          systemImage: showingLyrics ? "music.note" : "quote.bubble")
                        .contentTransition(.opacity)
                }
                .buttonStyle(PlayerGlassButtonStyle(tint: playbackTint.opacity(showingLyrics ? 0.60 : 0.36)))
                .disabled(audio.selected == nil)

                Button("Queue", systemImage: "list.bullet") { showingQueue = true }
                    .buttonStyle(PlayerGlassButtonStyle(tint: playbackTint.opacity(0.38)))
            }
            .pairedGlass(spacing: 6)
            .padding(.horizontal, 14)
            .padding(.bottom, 8)
            .padding(.top, 8)
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { playerFooterHeight = $0 }
            .background(alignment: .top) {
                playerFooterBackdrop
            }
        }
        .background {
            PlayerStageBackdrop(stage: playerStage, artwork: slidingArtwork,
                                blurFullBleed: showingLyrics && song != nil, mixArtwork: mixingArtwork)
        }
        .playerBackSwipe {
            if showingLyrics { setShowingLyrics(false) } else { showingPlayer = false }
        }
        .preferredColorScheme(.dark)
        .tint(playbackTint)
        .sheet(isPresented: $showingQueue) {
            PlaybackQueueView(audio: audio, tint: lavender)
        }
        .sheet(item: $editingLyrics) { song in
            NavigationStack {
                LyricsTimingEditor(audio: audio, song: song)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Done") { editingLyrics = nil } }
                    }
            }
        }
        .task(id: lookup) {
            await playerLyrics.load(lookup, song: audio.selected, duration: audio.duration)
        }
        .onChange(of: audio.mixArtworkID, initial: true) { _, id in
            guard id != nil, shuffleMixArtwork else { return }
            shuffledMixEffect = MixArtworkEffect.allCases.filter { $0 != shuffledMixEffect }.randomElement()
                ?? mixArtworkEffect
        }
        .task(id: nextLookup) {
            guard let nextSong, let nextLookup, mixCoverCache[nextLookup] == nil,
                  let data = await AlbumArtwork.shared.data(for: nextSong, online: online),
                  !Task.isCancelled, let image = PlayerStageBackdrop.thumbnail(from: data) else { return }
            if playerStage != .cover { _ = PlayerStageBackdrop.blurredMixCover(image) }
            _ = PlayerStageBackdrop.playbackTint(from: image)
            if mixCoverCache.count >= 3, let discard = mixCoverCache.keys.first(where: { $0 != artworkRequest.lookup }) {
                mixCoverCache.removeValue(forKey: discard)
            }
            mixCoverCache[nextLookup] = image
        }
        .task(id: artworkRequest) {
            var incoming = artworkRequest.lookup.flatMap { mixCoverCache[$0] }
            if incoming == nil, let song, let data = await AlbumArtwork.shared.data(for: song, online: online) {
                incoming = PlayerStageBackdrop.thumbnail(from: data)
            }
            guard !Task.isCancelled else { return }
            if playerStage != .cover, let incoming { _ = PlayerStageBackdrop.blurredMixCover(incoming) }
            let tint = incoming.flatMap { PlayerStageBackdrop.playbackTint(from: $0) }
            if let song, audio.mixArtworkHandoff == song.id {
                stageArtwork = incoming
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.26)) { coverTint = tint }
                previousStageArtwork = nil
                artworkStart = artworkPosition - 1
                displayedTrackStep = artworkRequest.trackStep
                return
            }
            artworkDirection = artworkRequest.trackStep < displayedTrackStep ? -1 : 1
            displayedTrackStep = artworkRequest.trackStep
            artworkStart = artworkPosition
            let destination = artworkPosition + 1
            let animation: Animation? = reduceMotion || stageArtwork == nil ? nil : .smooth(duration: 0.44)
            withAnimation(animation) {
                previousStageArtwork = stageArtwork
                stageArtwork = incoming
                coverTint = tint
                artworkPosition = destination
            } completion: {
                if artworkPosition == destination { previousStageArtwork = nil }
            }
        }
    }

    private func setShowingLyrics(_ visible: Bool) {
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.32, extraBounce: 0)) {
            showingLyrics = visible
        }
    }

    private var playerFooterBackdrop: some View {
        let fadeHeight: CGFloat = 38
        let extensionHeight = max(playerBottomInset, 34) + 12
        return Rectangle()
            .fill(.regularMaterial)
            .overlay(alignment: .bottom) {
                LinearGradient(stops: [
                    .init(color: .clear, location: 0),
                    .init(color: PlayerStageBackdrop.base, location: 0.75)
                ], startPoint: .top, endPoint: .bottom)
                .frame(height: extensionHeight + 30)
            }
            .frame(height: playerFooterHeight + fadeHeight + extensionHeight)
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                        .frame(height: fadeHeight)
                    Rectangle()
                }
            }
            .frame(height: playerFooterHeight, alignment: .top)
            .offset(y: -fadeHeight)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var playerPage: some View {
        Group {
            playerCover
                .overlay(alignment: .topTrailing) { coverBufferingIndicator }
            VStack(alignment: .leading, spacing: 4) {
                if let incoming = audio.mixingInto {
                    Text("Mixing into \(incoming)")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                } else if let name = audio.mixName, let position = audio.queuePosition {
                    Text("\(name) · \(position + 1) of \(audio.queueCount)")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                PlaybackPositionControl(playhead: audio.playhead, duration: audio.duration, seeking: $seeking,
                                        seek: audio.seek(to:))

                transportControls
                    .padding(.top, 8)
            }
            if let song = audio.selected {
                PlayerLyricPreview(audio: audio, playhead: audio.playhead, phase: playerLyrics.phase(for: song),
                                   tint: playbackTint.opacity(0.13)) {
                    setShowingLyrics(true)
                }
            }
            if let next = audio.nextPlayableSong {
                upNextPreview(next)
            }
        }
    }

    private func upNextPreview(_ song: LocalSong) -> some View {
        Button {
            showingQueue = true
        } label: {
            HStack(spacing: 10) {
                SongArtwork(song: song, online: false) {
                    Image(systemName: "music.note")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.white.opacity(0.12))
                }
                .frame(width: 43, height: 43)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Up Next").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    Text(song.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(song.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(11)
            .contentShape(Rectangle())
            .playerGlass(cornerRadius: 20, interactive: true, tint: .white.opacity(0.06))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the playback queue")
    }

    private var transportControls: some View {
        HStack(spacing: 20) {
            ForEach(PlayerControl.allCases) { control in
                Button {
                    switch control {
                    case .previous: audio.step(by: -1)
                    case .playback: audio.togglePlayback()
                    case .next: audio.step(by: 1)
                    }
                } label: {
                    Image(systemName: control.symbol(playing: audio.isPlaying))
                        .font(.system(size: control == .playback ? 27 : 21, weight: .semibold))
                        .frame(width: control == .playback ? 68 : 51,
                               height: control == .playback ? 68 : 51)
                        .playerGlassCircle(tint: playbackTint.opacity(control == .playback ? 0.62 : 0.38))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(control.label(playing: audio.isPlaying))
                .disabled(audio.selected == nil)
            }
        }
        .pairedGlass(spacing: 8)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var playerCover: some View {
        if audio.selected != nil {
            Color.clear
                .aspectRatio(playerStage == .immersive ? 1.07 : 1, contentMode: .fit)
                .overlay {
                    if let mixingArtwork {
                        mixingArtwork
                    } else {
                        if slidingArtwork.image == nil {
                            deviceFace
                        }
                        if playerStage != .immersive {
                            slidingArtwork
                        }
                    }
                }
                .overlay(alignment: .bottom) {
                    coverTitle
                        .padding(.top, 38)
                        .background {
                            if playerStage != .immersive {
                                LinearGradient(colors: [.clear, .black.opacity(0.82)],
                                               startPoint: .top, endPoint: .bottom)
                            }
                        }
                        .environment(\.colorScheme, .dark)
                }
                .clipShape(RoundedRectangle(cornerRadius: playerStage == .immersive ? 0 : 20))
        } else {
            VStack(spacing: 0) {
                deviceFace
                coverTitle
            }
        }
    }

    @ViewBuilder
    private var coverBufferingIndicator: some View {
        if audio.buffering {
            ProgressView()
                .accessibilityLabel("Buffering")
                .tint(.white)
                .frame(width: 42, height: 42)
                .playerGlass(cornerRadius: 21, tint: .black.opacity(0.35))
                .padding(12)
                .allowsHitTesting(false)
        }
    }

    private var coverTitle: some View {
        HStack(alignment: .bottom, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(audio.selected?.title ?? "Choose a song")
                    .font(.largeTitle.weight(.bold))
                    .lineLimit(2)
                    .accessibilityAddTraits(.isHeader)
                Text(audio.selected?.artist ?? "Import audio from your library.")
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let track = audio.selected?.catalogTrack {
                    Text("\(track.album) · \(track.licenseLabel) · Internet Archive")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
    }

    private var deviceFace: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(theme.name)
                    .font(.system(.title2, design: .rounded, weight: .black))
                Spacer(minLength: 0)
                Text(theme.decade)
                    .font(.system(.caption, design: .monospaced, weight: .bold))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(accent.opacity(0.19), in: Capsule())
            }
            ZStack {
                RoundedRectangle(cornerRadius: 25)
                    .fill(LinearGradient(colors: [ink, Color(red: 0.13, green: 0.20, blue: 0.37)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                if theme == .eighties {
                    cassetteWindow
                } else {
                    Image(systemName: theme.symbol)
                        .font(.system(size: 93, weight: .bold))
                        .rotationEffect(.degrees(-11))
                        .foregroundStyle(accent)
                        .shadow(color: pink, radius: 0, x: 4, y: 5)
                }
                Image(systemName: "sparkle")
                    .font(.system(size: 26, weight: .heavy))
                    .foregroundStyle(pink)
                    .rotationEffect(.degrees(12))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(12)
                Image(systemName: "music.note")
                    .font(.system(size: 20, weight: .heavy))
                    .rotationEffect(.degrees(-15))
                    .foregroundStyle(lavender)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    .padding(13)
            }
            .frame(height: 154)
            .accessibilityHidden(true)
        }
        .padding(15)
        .playerGlass(cornerRadius: 30, tint: activeGlassTint)
    }

    private var cassetteWindow: some View {
        HStack(spacing: 18) {
            cassetteReel
            RoundedRectangle(cornerRadius: 4)
                .fill(ink)
                .frame(width: 26, height: 12)
            cassetteReel
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 16)
        .background {
            RoundedRectangle(cornerRadius: 24).fill(lavender)
                .shadow(color: pink, radius: 0, x: 4, y: 5)
        }
        .rotationEffect(.degrees(-6))
    }

    private var cassetteReel: some View {
        ZStack {
            Circle().fill(paper)
            Circle().strokeBorder(ink, lineWidth: 2)
            CassetteSpindle(playhead: audio.playhead, ink: ink)
        }
        .frame(width: 52, height: 52)
    }

    private var library: some View {
        NavigationStack(path: $libraryPath) {
            VStack(spacing: 0) {
                header
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        discoveryShortcut("Downloaded Songs", symbol: "arrow.down.circle.fill", color: lavender) {
                            showingDownloads = true
                        }
                        PlaylistMixGrid(store: mixStore, audio: audio, heading: "Playlists") { id in
                            libraryPath.append(id)
                        }
                    }
                    .frame(maxWidth: 620)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 16)
                    .frame(maxWidth: .infinity)
                }
            }
            .background { pageBackground.ignoresSafeArea() }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: UUID.self) { id in
                if let playlist = mixStore.playlists.first(where: { $0.id == id }) {
                    LibraryPlaylistView(store: mixStore, audio: audio, playlist: playlist, eraAccent: accent) { editing in
                        editingLibraryPlaylist = editing
                    }
                    .toolbar(.hidden, for: .navigationBar)
                }
            }
        }
    }

    private var downloadedSongs: some View {
        let songs = audio.songs
        let filtered = songs.filter {
            downloadedSongQuery.isEmpty || $0.title.localizedStandardContains(downloadedSongQuery)
                || $0.artist.localizedStandardContains(downloadedSongQuery)
        }
        return NavigationStack {
            List(filtered) { song in
                localSongRow(song, source: songs)
                    .modifier(SongSwipeActions(audio: audio, song: song))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            .modifier(LibraryListStyle())
            .background { pageBackground.ignoresSafeArea() }
            .overlay {
                if songs.isEmpty {
                    ContentUnavailableView("No downloaded songs", systemImage: "arrow.down.circle",
                                           description: Text("Download music in Search or import audio from Files."))
                } else if filtered.isEmpty {
                    ContentUnavailableView.search(text: downloadedSongQuery)
                }
            }
            .searchable(text: $downloadedSongQuery, prompt: "Search songs or artists")
            .navigationTitle("Downloaded Songs")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { showingDownloads = false }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Import Audio", systemImage: "plus") { importing = true }
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.audio], allowsMultipleSelection: true) {
                switch $0 {
                case .success(let urls): audio.importAudio(urls)
                case .failure(let error): audio.error = error.localizedDescription
                }
            }
        }
    }

    private var search: some View {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let localMatches = audio.songs.filter {
            $0.title.localizedStandardContains(query) || $0.artist.localizedStandardContains(query)
        }
        return List {
            Group {
                HStack {
                    Text("Search")
                        .font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("Download Browser", systemImage: "safari") {
                        let library = audio
                        downloadBrowser.onDownload = { [weak library] url, name, finished in
                            if let library {
                                library.saveBrowserDownload(url, suggestedName: name, finished: finished)
                            } else {
                                try? FileManager.default.removeItem(at: url)
                                finished()
                            }
                        }
                        downloadBrowser.onFailure = { [weak library] name in library?.reportBrowserDownloadFailure(name) }
                        showingDownloadBrowser = true
                    }
                    .buttonStyle(PlayerGlassButtonStyle())
                }
                Button("Offline Downloader V2", systemImage: "arrow.down.circle") {
                    showingSpotDL = true
                }
                .buttonStyle(PlayerGlassButtonStyle())
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    TextField("Song, artist, release, or genre", text: $searchQuery)
                        .submitLabel(.search)
                }
                .padding(13)
                .playerGlass(cornerRadius: 22)

                if query.isEmpty, !audio.offlineMode {
                    genreGrid
                }
                if !query.isEmpty && !localMatches.isEmpty {
                    Text("From your library").font(.headline).accessibilityAddTraits(.isHeader)
                    ForEach(localMatches) { song in
                        localSongRow(song, source: localMatches)
                            .modifier(SongSwipeActions(audio: audio, song: song))
                    }
                }
                if !audio.offlineMode || !query.isEmpty { OpenCatalogView(audio: audio, query: query) }
            }
            .listRowInsets(EdgeInsets(top: 4, leading: 22, bottom: 4, trailing: 22))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        }
        .modifier(LibraryListStyle())
    }

    private var genreGrid: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("Browse by genre")
                .font(.system(.title2, design: .rounded, weight: .black))
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), spacing: 10)], spacing: 10) {
                ForEach(genres) { genre in
                    Button {
                        searchQuery = genre.title
                    } label: {
                        ZStack(alignment: .bottomTrailing) {
                            LinearGradient(colors: [genre.tint, genre.tint.opacity(0.72)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing)
                            Image(systemName: genre.symbol)
                                .font(.system(size: 46, weight: .bold))
                                .rotationEffect(.degrees(-15))
                                .foregroundStyle(.white.opacity(0.22))
                                .offset(x: 4, y: 7)
                                .accessibilityHidden(true)
                            Text(genre.title)
                                .font(.subheadline.weight(.heavy))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                                .padding(12)
                        }
                        .frame(minHeight: 74)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Searches the free catalog")
                }
            }
        }
    }

    private var profile: some View {
        let column = dynamicTypeSize.isAccessibilitySize ? GridItem.Size.flexible() : .adaptive(minimum: 150)
        return VStack(alignment: .leading, spacing: 14) {
            Text("Settings")
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: [GridItem(column, spacing: 12, alignment: .top)], spacing: 12) {
                settingsCard("Library & Downloads", icon: "tray.full") {
                    settingsLink("Manage Songs") { showingSongManagement = true }
                    Divider()
                    settingsLink("Offline Downloader V2") { showingSpotDL = true }
                    Divider()
                    Toggle("Offline Mode", isOn: $audio.offlineMode)
                        .font(.subheadline)
                        .tint(accent)
                        .frame(minHeight: 44)
                }
                settingsCard("Player & Appearance", icon: "square.stack") {
                    settingsLink("Player Layout", detail: playerStage.name) { showingStagePicker = true }
                    Divider()
                    settingsLink("Mix Artwork Effect", detail: shuffleMixArtwork ? "Shuffle" : mixArtworkEffect.title) {
                        showingMixEffectPicker = true
                    }
                    Divider()
                    settingsLink("Era Appearance") { showingEraSettings = true }
                }
                settingsCard("Sound", icon: "waveform") {
                    settingsLink("Sound Profiles & EQ") { showingSoundSettings = true }
                }
                settingsCard("About Muuzy", icon: "info.circle") {
                    settingsLink("Changelog") { showingChangelog = true }
                }
            }
        }
    }

    private func settingsCard<Content: View>(_ title: String, icon: String,
                                              @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: icon)
                .font(.title3.weight(.semibold))
                .foregroundStyle(isDark ? accent : ink)
                .accessibilityHidden(true)
            Text(title)
                .font(.subheadline.bold())
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, 4)
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .playerGlass(cornerRadius: 20)
    }

    private func settingsLink(_ title: String, detail: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline)
                    if let detail {
                        Text(detail).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var soundSettings: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Equalizer", isOn: $audio.soundEQEnabled)
                    Menu {
                        ForEach(SoundProfile.allCases) { profile in
                            Button(profile.rawValue) { audio.setSoundProfile(profile) }
                        }
                    } label: {
                        LabeledContent("Sound Profile",
                                       value: SoundProfile.allCases.first { $0.gains == audio.soundGains }?.rawValue ?? "Custom")
                    }
                    .disabled(!audio.soundEQEnabled)
                } footer: {
                    Text("Applies to downloaded and imported songs, including playlist mixes.")
                }

                Section("Equalizer Bands") {
                    ForEach(SoundProfile.bands.indices, id: \.self) { index in
                        let label = SoundProfile.bands[index].label
                        let gain = audio.soundGains[index]
                        VStack(alignment: .leading, spacing: 5) {
                            LabeledContent(label, value: "\(gain.formatted(.number.sign(strategy: .always()))) dB")
                            Slider(value: Binding(
                                get: { audio.soundGains[index] },
                                set: { audio.setSoundGain($0, band: index) }
                            ), in: -9...9, step: 1)
                            .accessibilityLabel(label)
                            .accessibilityValue("\(Int(gain)) decibels")
                        }
                    }
                    Button("Reset to Flat") { audio.setSoundProfile(.flat) }
                }
                .disabled(!audio.soundEQEnabled)
            }
            .glassListBackground()
            .navigationTitle("Sound Profiles & EQ")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showingSoundSettings = false }
                }
            }
        }
    }

    private var changelog: some View {
        NavigationStack {
            List {
                Section("Player") {
                    Text("Sound Profiles & EQ adds presets and five adjustable bands for local playback.")
                    Text("Swipe the Now Playing pill left or right to change tracks. Swipe up to expand it.")
                    Text("Full-screen controls use colors from the current cover art.")
                    Text("Mix artwork transitions reuse blurred backdrops to reduce rendering work.")
                }
                Section("Library & Queue") {
                    Text("Home focuses on discovery and recent listening. Playlist Mix lives in Library.")
                    Text("Playlist controls have progressive blur and a back gesture.")
                    Text("Open Mix This Playlist from a playlist’s waveform menu. Opening a transition editor pauses playback.")
                    Text("The playback queue shows song artwork.")
                }
                Section("Lyrics & Settings") {
                    Text("Mini-lyrics animate between lines, and full-screen Lyrics has higher transport controls.")
                    Text("Settings uses a card grid grouped by feature.")
                }
            }
            .glassListBackground()
            .navigationTitle("Changelog")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showingChangelog = false }
                }
            }
        }
    }

    private var mixEffectPicker: some View {
        NavigationStack {
            Form {
                Toggle("Shuffle Effects", isOn: $shuffleMixArtwork)
                Picker("Animation", selection: $mixArtworkEffect) {
                    ForEach(MixArtworkEffect.allCases) { effect in
                        Text(effect.title).tag(effect)
                    }
                }
                .pickerStyle(.inline)
                .disabled(shuffleMixArtwork)
            }
            .glassListBackground()
            .navigationTitle("Mix Artwork Effect")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showingMixEffectPicker = false }
                }
            }
        }
    }

    private func localSongRow(_ song: LocalSong, source: [LocalSong]) -> some View {
        HStack(spacing: 0) {
            localSongButton(song, source: source)
            QueuePlacementMenu(title: song.title) { audio.enqueue(song, at: $0) }
        }
    }

    private func localSongButton(_ song: LocalSong, source: [LocalSong]) -> some View {
        Button {
            audio.play(song, in: source)
        } label: {
            HStack(spacing: 11) {
                SongArtwork(song: song, online: false) {
                    Image(systemName: "music.note").font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(lavender.opacity(0.25))
                }
                .frame(width: 43, height: 43)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(song.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(song.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if audio.selected?.id == song.id && audio.isPlaying {
                    Image(systemName: "waveform")
                        .accessibilityLabel("Playing")
                } else {
                    Image(systemName: "play.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func songRow(_ title: String, detail: String, icon: String, artwork: LocalSong? = nil) -> some View {
        HStack(spacing: 12) {
            Group {
                if let artwork {
                    SongArtwork(song: artwork, online: !audio.offlineMode) { songRowPlaceholder }
                } else {
                    songRowPlaceholder
                }
            }
                .frame(width: 43, height: 43)
                .clipShape(RoundedRectangle(cornerRadius: 13))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: icon)
                .foregroundStyle(isDark ? accent : ink)
                .accessibilityHidden(true)
        }
        .padding(11)
        .playerGlass(cornerRadius: 22, interactive: true)
    }

    private var songRowPlaceholder: some View {
        Image(systemName: "music.note")
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(lavender.opacity(0.27))
    }

    private var eraSettings: some View {
        NavigationStack {
            List {
                Section("Appearance") {
                    Picker("Player theme", selection: $themeOverride) {
                        Text("Default (\(era.decade))").tag(0)
                        ForEach(Era.allCases) { era in
                            Text(era.name).tag(era.rawValue)
                        }
                    }
                    Picker("Accent", selection: $accentName) {
                        Text("Match theme").tag("Era")
                        ForEach(accents, id: \.name) { entry in
                            Text(entry.name).tag(entry.name)
                        }
                    }
                }
                Button("Reset appearance") {
                    themeOverride = 0
                    accentName = "Era"
                }
            }
            .glassListBackground()
            .navigationTitle("Era Appearance")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showingEraSettings = false }
                }
            }
        }
    }

}

private struct PlaybackPositionControl: View {
    @ObservedObject var playhead: PlaybackPlayhead
    let duration: TimeInterval
    @Binding var seeking: Bool
    let seek: (TimeInterval) -> Void
    @State private var seekPosition: TimeInterval = 0

    var body: some View {
        VStack(spacing: 4) {
            Slider(value: Binding(
                get: { seeking ? seekPosition : playhead.time },
                set: {
                    seekPosition = $0
                    if !seeking { seek($0) }
                }
            ), in: 0...max(duration, 0.01)) { editing in
                if editing {
                    seekPosition = playhead.time
                    seeking = true
                } else {
                    seek(seekPosition)
                    seeking = false
                }
            }
            .accessibilityLabel("Playback position")
            .disabled(duration <= 0)
            HStack {
                Text(formattedTime(seeking ? seekPosition : playhead.time))
                Spacer()
                Text(formattedTime(duration))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    private func formattedTime(_ interval: TimeInterval) -> String {
        let seconds = Int(interval.rounded(.down))
        return "\(seconds / 60):\(String(format: "%02d", seconds % 60))"
    }
}

private struct CassetteSpindle: View {
    @ObservedObject var playhead: PlaybackPlayhead
    let ink: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: "gearshape.fill")
            .font(.system(size: 29, weight: .medium))
            .foregroundStyle(ink)
            .rotationEffect(.degrees(reduceMotion ? 0 : playhead.time * 50))
            .animation(reduceMotion ? nil : .linear(duration: 0.2), value: playhead.time)
    }
}


struct PlayerRoutePicker: UIViewRepresentable {
    var routeTint: Color? = nil
    @Environment(\.colorScheme) private var colorScheme

    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.prioritizesVideoDevices = false
        return view
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) {
        view.tintColor = routeTint.map { UIColor($0) } ?? (colorScheme == .dark ? .white : .black)
        view.activeTintColor = routeTint.map { UIColor($0) } ?? .systemPurple
    }
}


private struct LibraryListStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .listRowSpacing(4)
    }
}
