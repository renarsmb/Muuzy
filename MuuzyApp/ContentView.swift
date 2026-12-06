import Combine
import Foundation
import SwiftUI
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
            case .library: selected ? "books.vertical.fill" : "books.vertical"
            case .search: "magnifyingglass"
            case .profile: selected ? "person.crop.circle.fill" : "person.crop.circle"
            }
        }
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .title) private var wordmarkSize = 39.0
    @StateObject private var audio = AudioLibrary()
    @StateObject private var mixStore = PlaylistMixStore()
    @StateObject private var themeStore = PlayerThemeStore()
    @AppStorage("muuzy.era") private var era: Era = .eighties
    @AppStorage("muuzy.year") private var storedYear = 0
    @AppStorage("muuzy.theme") private var themeOverride = 0
    @AppStorage("muuzy.accent") private var accentName = "Era"
    @AppStorage("muuzy.controls") private var controlOrder = "previous,playback,next"
    @State private var page: Page = .home
    @State private var showingTimeMachine = false
    @State private var showingPlayer = false
    @State private var editingFromPlayer = false
    @State private var searchQuery = ""
    @State private var customization = false
    @State private var showingEraSettings = false
    @State private var importing = false
    @State private var showingMixes = false
    @State private var seeking = false
    @State private var seekPosition: Double = 0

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
    private let timer = Timer.publish(every: 0.2, on: .main, in: .common).autoconnect()
    private var theme: Era { Era(rawValue: themeOverride) ?? era }
    private var accent: Color { accents.first { $0.name == accentName }?.color ?? theme.accent }
    private let ink = Color(red: 0.13, green: 0.10, blue: 0.22)
    private let paper = Color(red: 1, green: 0.97, blue: 0.89)
    private let lavender = Color(red: 0.81, green: 0.72, blue: 1)
    private let pink = Color(red: 1, green: 0.69, blue: 0.79)
    private var isDark: Bool { colorScheme == .dark }
    private var surface: Color { isDark ? Color(red: 0.18, green: 0.15, blue: 0.24) : .white }
    private var outline: Color { isDark ? Color.white.opacity(0.65) : ink }
    private var year: Int? { era.years.contains(storedYear) ? storedYear : nil }
    private var controls: [PlayerControl] {
        let saved = controlOrder.split(separator: ",").compactMap { PlayerControl(rawValue: String($0)) }
        return Set(saved).count == PlayerControl.allCases.count && saved.count == PlayerControl.allCases.count
            ? saved : PlayerControl.allCases
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    switch page {
                    case .home: home
                    case .library: library
                    case .search: search
                    case .profile: profile
                    }
                }
                .frame(maxWidth: 560)
                .padding(.horizontal, 22)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity)
            }
            .id(page == .home && showingTimeMachine ? "Time Machine" : page.rawValue)
            .scrollDismissesKeyboard(.interactively)
            if page != .profile { nowPlayingPill }
            navigation
        }
        .background { pageBackground.ignoresSafeArea() }
        .tint(isDark ? accent : ink)
        .onReceive(timer) { _ in audio.refresh() }
        .onChange(of: audio.selected?.id) { _, _ in seeking = false }
        .fullScreenCover(isPresented: $customization) { themeEditor }
        .sheet(isPresented: $showingPlayer, onDismiss: { seeking = false }) { playerOverlay }
        .sheet(isPresented: $showingEraSettings) { eraSettings }
        .sheet(isPresented: $showingMixes) {
            PlaylistMixView(store: mixStore, audio: audio) { showingMixes = false }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio], allowsMultipleSelection: true) {
            switch $0 {
            case .success(let urls): audio.importAudio(urls)
            case .failure(let error): audio.error = error.localizedDescription
            }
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
        ZStack {
            (isDark ? Color(red: 0.10, green: 0.08, blue: 0.15) : paper)
            Canvas { context, size in
                var dots = Path()
                for x in stride(from: 8.0, to: size.width, by: 18) {
                    for y in stride(from: 8.0, to: size.height, by: 18) {
                        dots.addEllipse(in: CGRect(x: x, y: y, width: 1.4, height: 1.4))
                    }
                }
                context.fill(dots, with: .color(outline.opacity(0.17)))
            }
        }
        .accessibilityHidden(true)
    }

    private var header: some View {
        HStack {
            Text("Muuzy")
                .font(.system(size: wordmarkSize, weight: .black, design: .rounded))
                .tracking(-1.5)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button {
                customization = true
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(ink)
                    .frame(width: 46, height: 46)
                    .background(pink, in: RoundedRectangle(cornerRadius: 16))
                    .overlay {
                        RoundedRectangle(cornerRadius: 16).strokeBorder(ink, lineWidth: 2)
                            .allowsHitTesting(false)
                    }
                    .rotationEffect(.degrees(6))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Customize Player")
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 8)
    }

    private var nowPlayingPill: some View {
        HStack(spacing: 10) {
            Button {
                showingPlayer = true
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: "music.note")
                        .foregroundStyle(ink)
                        .frame(width: 31, height: 31)
                        .background(accent, in: RoundedRectangle(cornerRadius: 10))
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
        .padding(.leading, 9)
        .padding(.trailing, 4)
        .playerGlass(cornerRadius: 23)
        .simultaneousGesture(
            DragGesture(minimumDistance: 16).onEnded { drag in
                if Self.opensPlayer(for: drag.translation) { showingPlayer = true }
            }
        )
        .frame(maxWidth: 560)
        .padding(.horizontal, 16)
        .padding(.bottom, 7)
    }

    private var navigation: some View {
        HStack(spacing: 0) {
            ForEach(Page.allCases) { item in
                Button {
                    if item == .home { showingTimeMachine = false }
                    page = item
                } label: {
                    Image(systemName: item.symbol(selected: page == item))
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(page == item ? ink : Color.primary)
                        .frame(width: 52, height: 44)
                        .background(page == item ? accent : .clear, in: RoundedRectangle(cornerRadius: 15))
                        .overlay {
                            RoundedRectangle(cornerRadius: 15)
                                .strokeBorder(page == item ? ink : .clear, lineWidth: 2)
                                .allowsHitTesting(false)
                        }
                        .frame(maxWidth: .infinity, minHeight: 55)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.rawValue)
                .accessibilityAddTraits(page == item ? .isSelected : [])
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background {
            RoundedRectangle(cornerRadius: 24).fill(surface)
                .shadow(color: ink.opacity(isDark ? 0.35 : 0.20), radius: 0, x: 0, y: 4)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 24).strokeBorder(outline, lineWidth: 2)
                .allowsHitTesting(false)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 6)
    }

    private static func opensPlayer(for translation: CGSize) -> Bool {
        translation.height <= -28 && -translation.height > abs(translation.width)
    }

    private var home: some View {
        Group {
            if showingTimeMachine {
                Button {
                    showingTimeMachine = false
                } label: {
                    Label("Home", systemImage: "chevron.left")
                        .font(.subheadline.weight(.bold))
                }
                .buttonStyle(.bordered)
                timeMachine
            } else {
                Button {
                    showingTimeMachine = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.title2.weight(.bold))
                            .accessibilityHidden(true)
                        Text("Time Machine")
                            .font(.system(.title3, design: .rounded, weight: .black))
                        Spacer()
                        Image(systemName: "chevron.right").accessibilityHidden(true)
                    }
                    .foregroundStyle(ink)
                    .padding(14)
                    .background(lavender, in: RoundedRectangle(cornerRadius: 19))
                    .overlay {
                        RoundedRectangle(cornerRadius: 19).strokeBorder(ink, lineWidth: 2)
                            .allowsHitTesting(false)
                    }
                }
                .buttonStyle(.plain)

                if !audio.availableRecents.isEmpty {
                    VStack(alignment: .leading, spacing: 9) {
                        Text("Recently played")
                            .font(.system(.title2, design: .rounded, weight: .black))
                            .accessibilityAddTraits(.isHeader)
                        ForEach(audio.availableRecents.prefix(5)) { track in
                            Button {
                                audio.playRecent(track)
                            } label: {
                                songRow(track.title, detail: track.artist, icon: "play.fill")
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                OpenCatalogView(audio: audio, query: "", popularPreview: true)
                Button("Explore more music", systemImage: "magnifyingglass") {
                    searchQuery = ""
                    page = .search
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private var themeEditor: some View {
        ThemeEditor(store: themeStore, audio: audio, artwork: AnyView(playerArtwork),
                    controls: controls.map { control in
                        switch control {
                        case .previous: .previous
                        case .playback: .playPause
                        case .next: .next
                        }
                    })
    }

    private var playerOverlay: some View {
        VStack(spacing: 8) {
            HStack {
                Button {
                    showingPlayer = false
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.subheadline.weight(.bold))
                        .frame(width: 44, height: 44)
                        .playerGlass(cornerRadius: 22, interactive: true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close Now Playing")
                Spacer()
                Text("Now Playing")
                    .font(.system(.headline, design: .rounded, weight: .black))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button {
                    editingFromPlayer = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.subheadline.weight(.bold))
                        .frame(width: 44, height: 44)
                        .playerGlass(cornerRadius: 22, interactive: true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Customize Player")
            }
            .padding(.horizontal, 22)
            .padding(.top, 16)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let custom = themeStore.activeTheme {
                        ThemeCanvas(theme: custom, audio: audio, artwork: AnyView(playerArtwork))
                    } else {
                        playerPage
                    }
                }
                .frame(maxWidth: 560)
                .padding(.horizontal, 22)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity)
            }
        }
        .background { pageBackground.ignoresSafeArea() }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationContentInteraction(.resizes)
        .fullScreenCover(isPresented: $editingFromPlayer) { themeEditor }
    }

    private var playerPage: some View {
        Group {
            playerArtwork
            VStack(alignment: .leading, spacing: 8) {
                Text(audio.selected?.title ?? "Choose a song")
                    .font(.system(.largeTitle, design: .rounded, weight: .black))
                    .accessibilityAddTraits(.isHeader)
                Text(audio.selected?.artist ?? "Import audio from your library.")
                    .foregroundStyle(.secondary)
                if let track = audio.selected?.catalogTrack {
                    Text("\(track.album) · \(track.licenseLabel) · Internet Archive")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if audio.buffering {
                    ProgressView("Buffering")
                        .font(.footnote)
                }
                if let name = audio.mixName, let position = audio.queuePosition {
                    Text(audio.mixingInto.map { "Mixing into \($0)" }
                         ?? "\(name) · \(position + 1) of \(audio.queueCount)")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                Slider(value: Binding(
                    get: { seeking ? seekPosition : audio.time },
                    set: {
                        seekPosition = $0
                        if !seeking { audio.seek(to: $0) }
                    }
                ), in: 0...max(audio.duration, 0.01)) { editing in
                    if editing {
                        seekPosition = audio.time
                        seeking = true
                    } else {
                        audio.seek(to: seekPosition)
                        seeking = false
                    }
                }
                .accessibilityLabel("Playback position")
                .disabled(audio.duration <= 0)
                HStack {
                    Text(formattedTime(seeking ? seekPosition : audio.time))
                    Spacer()
                    Text(formattedTime(audio.duration))
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)

                HStack(spacing: 12) {
                    ForEach(controls) { control in
                        Button {
                            switch control {
                            case .previous: audio.step(by: -1)
                            case .playback: audio.togglePlayback()
                            case .next: audio.step(by: 1)
                            }
                        } label: {
                            Image(systemName: control.symbol(playing: audio.isPlaying))
                                .font(.system(size: 23, weight: .black))
                                .frame(maxWidth: .infinity, minHeight: 59)
                                .foregroundStyle(ink)
                                .background {
                                    RoundedRectangle(cornerRadius: 20)
                                        .fill(control == .playback ? accent : control == .previous ? lavender : pink)
                                        .shadow(color: ink.opacity(0.6), radius: 0, x: 2, y: 4)
                                }
                                .overlay {
                                    RoundedRectangle(cornerRadius: 20).strokeBorder(ink, lineWidth: 2)
                                        .allowsHitTesting(false)
                                }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(control.label(playing: audio.isPlaying))
                        .disabled(audio.selected == nil)
                    }
                }
                .padding(.top, 8)
            }
        }
    }

    @ViewBuilder
    private var playerArtwork: some View {
        if let track = audio.selected?.catalogTrack {
            CatalogArtwork(url: track.artworkURL)
                .frame(maxWidth: .infinity)
                .frame(height: 228)
                .clipShape(RoundedRectangle(cornerRadius: 27))
        } else {
            deviceFace
        }
    }

    private var deviceFace: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(theme.name)
                    .font(.system(.title2, design: .rounded, weight: .black))
                Spacer(minLength: 0)
                Text(theme == era ? (year.map { String($0) } ?? era.decade) : theme.decade)
                    .font(.system(.caption, design: .monospaced, weight: .bold))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(paper, in: Capsule())
                    .rotationEffect(.degrees(5))
            }
            ZStack {
                RoundedRectangle(cornerRadius: 25).fill(ink)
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
        .foregroundStyle(ink)
        .padding(15)
        .background {
            RoundedRectangle(cornerRadius: 30).fill(accent)
                .shadow(color: isDark ? lavender.opacity(0.65) : ink, radius: 0, x: 4, y: 5)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 30).strokeBorder(ink, lineWidth: 2.5)
                .allowsHitTesting(false)
        }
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
            Image(systemName: "gearshape.fill")
                .font(.system(size: 29, weight: .medium))
                .foregroundStyle(ink)
                .rotationEffect(.degrees(reduceMotion ? 0 : audio.time * 50))
                .animation(.linear(duration: 0.2), value: audio.time)
        }
        .frame(width: 52, height: 52)
    }

    private var timeMachine: some View {
        let tracks = EraTrack.picks.filter { track in
            year.map { track.year == $0 } ?? era.years.contains(track.year)
        }
        return Group {
            TimeMachineScene(yearLabel: year.map { String($0) } ?? era.decade, track: tracks.first,
                             onSelect: searchForEraTrack)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(Era.allCases) { entry in
                        Button {
                            era = entry
                            storedYear = 0
                            themeOverride = 0
                        } label: {
                            Text(entry.decade)
                                .font(.system(.subheadline, design: .rounded, weight: .bold))
                                .foregroundStyle(ink)
                                .padding(.horizontal, 11)
                                .frame(minHeight: 44)
                                .background(era == entry ? entry.accent : paper, in: Capsule())
                                .overlay {
                                    Capsule().strokeBorder(ink, lineWidth: 1.5)
                                        .allowsHitTesting(false)
                                }
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(era == entry ? .isSelected : [])
                    }
                }
            }
            Picker("Year", selection: Binding(
                get: { year ?? 0 },
                set: { storedYear = $0; themeOverride = 0 }
            )) {
                Text("Whole decade").tag(0)
                ForEach(Array(era.years), id: \.self) { year in
                    Text(String(year)).tag(year)
                }
            }
            if tracks.count > 1 {
                Text(year.map { "More from \($0)" } ?? "More from the \(era.decade)")
                    .font(.system(.title2, design: .rounded, weight: .black))
                    .accessibilityAddTraits(.isHeader)
                ForEach(tracks.dropFirst(), content: eraTrackRow)
            } else if tracks.isEmpty {
                Text("No curated picks for this year yet. Try the whole decade to see more.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var library: some View {
        Group {
            HStack {
                Text("Your Library")
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button {
                    importing = true
                } label: {
                    Label("Import Audio", systemImage: "plus")
                }
                .buttonStyle(.bordered)
            }
            if audio.songs.isEmpty {
                Text("Import an audio file from Files to start listening.")
                    .foregroundStyle(.secondary)
            }
            Button {
                showingMixes = true
            } label: {
                Label("Playlist Mix", systemImage: "music.note.list")
                    .font(.headline)
            }
            .buttonStyle(.bordered)
            ForEach(audio.songs, content: localSongRow)
        }
    }

    private var search: some View {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let localMatches = audio.songs.filter {
            $0.title.localizedStandardContains(query) || $0.artist.localizedStandardContains(query)
        }
        return Group {
            Text("Search")
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField("Artist, release, or genre", text: $searchQuery)
                    .submitLabel(.search)
            }
            .padding(12)
            .background(surface, in: RoundedRectangle(cornerRadius: 15))
            .overlay {
                RoundedRectangle(cornerRadius: 15).strokeBorder(outline, lineWidth: 1.5)
                    .allowsHitTesting(false)
            }

            if !query.isEmpty && !localMatches.isEmpty {
                Text("From your library").font(.headline).accessibilityAddTraits(.isHeader)
                ForEach(localMatches, content: localSongRow)
            }
            OpenCatalogView(audio: audio, query: query)
        }
    }

    private var profile: some View {
        Group {
            Text("Profile and Settings")
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
            Button {
                customization = true
            } label: {
                HStack {
                    Label("Customize Player", systemImage: "slider.horizontal.3")
                    Spacer()
                    Image(systemName: "chevron.right")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                .padding(14)
                .background(surface, in: RoundedRectangle(cornerRadius: 17))
                .overlay {
                    RoundedRectangle(cornerRadius: 17).strokeBorder(outline, lineWidth: 1.5)
                        .allowsHitTesting(false)
                }
            }
            .buttonStyle(.plain)
            Button("Era appearance", systemImage: "paintpalette") { showingEraSettings = true }
                .buttonStyle(.bordered)
        }
    }

    private func localSongRow(_ song: LocalSong) -> some View {
        Button {
            audio.play(song)
        } label: {
            songRow(song.title, detail: song.artist, icon: "play.fill")
        }
        .buttonStyle(.plain)
    }

    private func searchForEraTrack(_ track: EraTrack) {
        searchQuery = "\(track.title) \(track.artist)"
        page = .search
    }

    private func eraTrackRow(_ track: EraTrack) -> some View {
        Button {
            searchForEraTrack(track)
        } label: {
            songRow(track.title, detail: "\(track.artist) · \(track.year)", icon: "magnifyingglass")
        }
        .buttonStyle(.plain)
        .accessibilityHint("Searches for the track in Muuzy")
    }

    private func songRow(_ title: String, detail: String, icon: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "music.note")
                .foregroundStyle(ink)
                .frame(width: 44, height: 44)
                .background(icon == "play.fill" ? pink : lavender, in: RoundedRectangle(cornerRadius: 13))
                .rotationEffect(.degrees(-5))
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
        .background(surface, in: RoundedRectangle(cornerRadius: 17))
        .overlay {
            RoundedRectangle(cornerRadius: 17).strokeBorder(outline, lineWidth: 1.5)
                .allowsHitTesting(false)
        }
    }

    private var eraSettings: some View {
        NavigationStack {
            List {
                Section("Appearance") {
                    Picker("Player theme", selection: $themeOverride) {
                        Text("Follow Time Machine").tag(0)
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
                Section("Drag to reorder player controls") {
                    ForEach(controls) { control in
                        Label(control.label(playing: false), systemImage: control.symbol(playing: false))
                    }
                    .onMove { from, to in
                        var updated = controls
                        updated.move(fromOffsets: from, toOffset: to)
                        controlOrder = updated.map(\.rawValue).joined(separator: ",")
                    }
                }
                Button("Reset customization") {
                    themeOverride = 0
                    accentName = "Era"
                    controlOrder = PlayerControl.allCases.map(\.rawValue).joined(separator: ",")
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Era Appearance")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showingEraSettings = false }
                }
            }
        }
    }

    private func formattedTime(_ interval: TimeInterval) -> String {
        let seconds = Int(interval.rounded(.down))
        return "\(seconds / 60):\(String(format: "%02d", seconds % 60))"
    }
}
