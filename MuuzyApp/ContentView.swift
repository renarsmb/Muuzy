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

    private enum HomeSection: String, CaseIterable {
        case player = "Now Playing"
        case machine = "Time Machine"
    }

    @StateObject private var audio = AudioLibrary()
    @AppStorage("muuzy.era") private var era: Era = .eighties
    @AppStorage("muuzy.year") private var storedYear = 0
    @AppStorage("muuzy.theme") private var themeOverride = 0
    @AppStorage("muuzy.accent") private var accentName = "Era"
    @AppStorage("muuzy.controls") private var controlOrder = "previous,playback,next"
    @State private var page: Page = .home
    @State private var homeSection: HomeSection = .player
    @State private var searchQuery = ""
    @State private var customization = false
    @State private var importing = false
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
            .id(page)
            .scrollDismissesKeyboard(.interactively)
            navigation
        }
        .background {
            LinearGradient(colors: [accent.opacity(0.13), Color(white: 0.055), Color(white: 0.055)],
                           startPoint: .topTrailing, endPoint: .bottomLeading)
                .ignoresSafeArea()
        }
        .preferredColorScheme(.dark)
        .tint(accent)
        .onReceive(timer) { _ in audio.refresh() }
        .onChange(of: audio.selected?.id) { _, _ in seeking = false }
        .sheet(isPresented: $customization) { customizationSheet }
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

    private var header: some View {
        Text("Muuzy")
            .font(.system(.title, design: .rounded, weight: .black))
            .accessibilityAddTraits(.isHeader)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 22)
            .padding(.vertical, 10)
    }

    private var navigation: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 0) {
                ForEach(Page.allCases) { item in
                    Button {
                        page = item
                    } label: {
                        Image(systemName: item.symbol(selected: page == item))
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundStyle(page == item ? accent : Color.secondary)
                            .frame(maxWidth: .infinity, minHeight: 54)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.rawValue)
                    .accessibilityAddTraits(page == item ? .isSelected : [])
                }
            }
        }
        .background(.bar)
    }

    private var home: some View {
        Group {
            Picker("Home section", selection: $homeSection) {
                ForEach(HomeSection.allCases, id: \.self) { section in
                    Text(section.rawValue).tag(section)
                }
            }
            .pickerStyle(.segmented)

            switch homeSection {
            case .player: playerPage
            case .machine: timeMachine
            }
        }
    }

    private var playerPage: some View {
        Group {
            Text("Now Playing")
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
            deviceFace
            VStack(alignment: .leading, spacing: 8) {
                Text(audio.selected?.title ?? "Choose a song")
                    .font(.system(.largeTitle, design: .rounded, weight: .bold))
                Text(audio.selected?.artist ?? "Import audio from your library.")
                    .foregroundStyle(.secondary)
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
                                .font(.title3.bold())
                                .frame(maxWidth: .infinity, minHeight: 57)
                                .foregroundStyle(control == .playback ? Color.black : Color.primary)
                                .background(
                                    control == .playback ? accent : .white.opacity(0.08),
                                    in: RoundedRectangle(cornerRadius: 16)
                                )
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

    private var deviceFace: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(theme.name.uppercased())
                Spacer()
                Text(theme == era ? (year.map { String($0) } ?? era.decade) : theme.decade)
            }
            .font(.caption.monospaced().weight(.semibold))
            .foregroundStyle(accent)
            ZStack {
                RoundedRectangle(cornerRadius: 20)
                    .fill(.black.opacity(0.55))
                if theme == .eighties {
                    HStack(spacing: 38) {
                        ForEach(0..<2, id: \.self) { _ in
                            ZStack {
                                Circle().strokeBorder(accent.opacity(0.65), lineWidth: 2)
                                Image(systemName: "gearshape.fill")
                                    .font(.system(size: 35))
                            }
                            .frame(width: 64, height: 64)
                        }
                    }
                    .padding(16)
                    .background(accent.opacity(0.12), in: Capsule())
                } else {
                    Image(systemName: theme.symbol)
                        .font(.system(size: 92, weight: .ultraLight))
                }
            }
            .foregroundStyle(accent)
            .frame(height: 155)
            .accessibilityHidden(true)
        }
        .padding(16)
        .background(accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 24))
        .overlay {
            RoundedRectangle(cornerRadius: 24).strokeBorder(accent.opacity(0.25), lineWidth: 1)
        }
    }

    private var timeMachine: some View {
        Group {
            VStack(alignment: .leading, spacing: 8) {
                Text("Time Machine")
                    .font(.system(.largeTitle, design: .rounded, weight: .black))
                    .accessibilityAddTraits(.isHeader)
                Text("Pick a decade or year to change the player and explore music from that era.")
                    .foregroundStyle(.secondary)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(Era.allCases) { entry in
                        Button(entry.decade) {
                            era = entry
                            storedYear = 0
                            themeOverride = 0
                        }
                        .buttonStyle(.bordered)
                        .tint(era == entry ? accent : Color.secondary)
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
            deviceFace

            let tracks = EraTrack.picks.filter { track in
                year.map { track.year == $0 } ?? era.years.contains(track.year)
            }
            Text(year.map { "Picks from \($0)" } ?? "Picks from the \(era.decade)")
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
            if tracks.isEmpty {
                Text("No curated picks for this year yet. Try the whole decade to see more.")
                    .foregroundStyle(.secondary)
            }
            ForEach(tracks, content: eraTrackRow)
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
            ForEach(audio.songs, content: localSongRow)

        }
    }

    private var search: some View {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let localMatches = audio.songs.filter {
            $0.title.localizedStandardContains(query) || $0.artist.localizedStandardContains(query)
        }
        let eraMatches = EraTrack.picks.filter {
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
                TextField("Song or artist", text: $searchQuery)
                    .submitLabel(.search)
            }
            .padding(12)
            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))

            if query.isEmpty {
                Text("Search your library and Time Machine picks.")
                    .foregroundStyle(.secondary)
            } else if localMatches.isEmpty && eraMatches.isEmpty {
                Text("No matches in your local library or Time Machine picks.")
                    .foregroundStyle(.secondary)
            } else {
                if !localMatches.isEmpty {
                    Text("Library").font(.headline).accessibilityAddTraits(.isHeader)
                    ForEach(localMatches, content: localSongRow)
                }
                if !eraMatches.isEmpty {
                    Text("Time Machine").font(.headline).accessibilityAddTraits(.isHeader)
                    ForEach(eraMatches, content: eraTrackRow)
                }
            }

            if !query.isEmpty, let url = EraTrack.spotifySearchURL(for: query) {
                Link(destination: url) {
                    Label("Search on Spotify", systemImage: "arrow.up.right")
                }
                .buttonStyle(.bordered)
            }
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
                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 15))
            }
            .buttonStyle(.plain)
        }
    }

    private func localSongRow(_ song: LocalSong) -> some View {
        Button {
            audio.play(song)
            homeSection = .player
            page = .home
        } label: {
            songRow(song.title, detail: song.artist, icon: "play.fill")
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func eraTrackRow(_ track: EraTrack) -> some View {
        if let url = track.spotifyURL {
            Link(destination: url) {
                songRow(track.title, detail: "\(track.artist) · \(track.year)", icon: "arrow.up.right")
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens Spotify search")
        }
    }

    private func songRow(_ title: String, detail: String, icon: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "music.note")
                .foregroundStyle(accent)
                .frame(width: 44, height: 44)
                .background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: icon)
                .foregroundStyle(accent)
                .accessibilityHidden(true)
        }
        .padding(11)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 15))
    }

    private var customizationSheet: some View {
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
            .navigationTitle("Customize")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { customization = false }
                }
            }
        }
    }

    private func formattedTime(_ interval: TimeInterval) -> String {
        let seconds = Int(interval.rounded(.down))
        return "\(seconds / 60):\(String(format: "%02d", seconds % 60))"
    }
}
