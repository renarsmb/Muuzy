import AVFoundation
import Combine
import PhotosUI
import SwiftUI

struct PlaylistMixView: View {
    @ObservedObject var store: PlaylistMixStore
    @ObservedObject var audio: AudioLibrary
    var onPlay: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var path: [UUID] = []

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                PlaylistMixGrid(store: store, audio: audio) { path.append($0) }
                    .frame(maxWidth: 620)
                    .padding(16)
                    .frame(maxWidth: .infinity)
            }
            .navigationTitle("Playlist Mix")
            .navigationDestination(for: UUID.self) { id in
                if let playlist = store.playlists.first(where: { $0.id == id }) {
                    PlaylistEditor(playlist: store.binding(for: playlist), audio: audio, onPlay: onPlay) { copy in
                        store.playlists.append(copy)
                    }
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

private extension PlaylistMixStore {
    func binding(for playlist: PlaylistMix) -> Binding<PlaylistMix> {
        Binding(
            get: { self.playlists.first { $0.id == playlist.id } ?? playlist },
            set: { updated in
                guard let index = self.playlists.firstIndex(where: { $0.id == playlist.id }) else { return }
                self.playlists[index] = updated
            }
        )
    }
}

struct PlaylistMixGrid: View {
    @ObservedObject var store: PlaylistMixStore
    @ObservedObject var audio: AudioLibrary
    var heading: String? = nil
    var onOpen: (UUID) -> Void
    @State private var newName = ""
    @State private var creating = false
    @State private var deleting: PlaylistMix?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                if let heading {
                    Text(heading).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                }
                Button("New Playlist", systemImage: "plus") {
                    newName = ""
                    creating = true
                }
                .buttonStyle(PlayerGlassButtonStyle())
            }
            if store.playlists.isEmpty {
                ContentUnavailableView("No playlists", systemImage: "music.note.list",
                                       description: Text("Create a playlist to mix songs from your library."))
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), spacing: 12)], spacing: 12) {
                ForEach(store.playlists) { playlist in
                    Button { onOpen(playlist.id) } label: {
                        MixGridTile(title: playlist.name, symbol: "music.note.list",
                                    song: cover(for: playlist), online: !audio.offlineMode,
                                    coverURL: store.coverURL(playlist.coverID))
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button(role: .destructive) {
                            deleting = playlist
                        } label: {
                            Label("Delete Playlist", systemImage: "trash")
                        }
                    }
                }
            }
        }
        .alert("New Playlist", isPresented: $creating) {
            TextField("Playlist name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Create") {
                let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { return }
                let playlist = PlaylistMix(name: name)
                store.playlists.append(playlist)
                onOpen(playlist.id)
            }
        }
        .confirmationDialog("Delete Playlist?", isPresented: Binding(
            get: { deleting != nil },
            set: { if !$0 { deleting = nil } }
        ), titleVisibility: .visible, presenting: deleting) { playlist in
            Button("Delete \(playlist.name)", role: .destructive) {
                store.playlists.removeAll { $0.id == playlist.id }
                store.removeUnusedCover(playlist.coverID)
            }
        }
    }

    private func cover(for playlist: PlaylistMix) -> LocalSong? {
        for entry in playlist.entries {
            if let song = audio.songs.first(where: { $0.libraryKey == entry.songKey }) { return song }
        }
        return nil
    }
}

private struct MixGridTile: View {
    let title: String
    var subtitle: String? = nil
    let symbol: String
    let song: LocalSong?
    let online: Bool
    var added: Bool? = nil
    var coverURL: URL? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Color.clear.aspectRatio(1, contentMode: .fit)
                .overlay {
                    PlaylistCoverArt(url: coverURL) {
                        if let song {
                            SongArtwork(song: song, online: online) { placeholder }
                        } else {
                            placeholder
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)
            Text(title).font(.subheadline.bold()).lineLimit(2)
            if let subtitle {
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            if let added {
                Label(added ? "Added" : "Add", systemImage: added ? "checkmark.circle.fill" : "plus.circle")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(added ? Color.secondary : Color.accentColor)
            }
        }
        .padding(9)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .playerGlass(cornerRadius: 18, interactive: added != true)
        .accessibilityElement(children: .combine)
    }

    private var placeholder: some View {
        Image(systemName: symbol)
            .font(.title2.weight(.semibold))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.accentColor.opacity(0.14))
    }
}

private struct PlaylistCoverArt<Fallback: View>: View {
    let url: URL?
    var preview: UIImage? = nil
    @ViewBuilder var fallback: () -> Fallback
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let artwork = preview ?? image {
                GeometryReader { geometry in
                    Image(uiImage: artwork)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .clipped()
                }
            } else {
                fallback()
            }
        }
        .task(id: url) {
            image = url.flatMap { UIImage(contentsOfFile: $0.path) }
        }
        .accessibilityHidden(true)
    }
}

struct LibraryPlaylistView: View {
    @ObservedObject var store: PlaylistMixStore
    @ObservedObject var audio: AudioLibrary
    let playlist: PlaylistMix
    let eraAccent: Color
    let onEditingChanged: (Bool) -> Void

    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .body) private var toolbarControlSize: CGFloat = 44
    @FocusState private var searching: Bool
    @State private var query = ""
    @State private var draft: PlaylistMix?
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var newCover: UIImage?
    @State private var loadingCover = false
    @State private var coverError: String?
    @State private var addingSongs = false
    @State private var showingMixer = false
    @State private var durations: [URL: TimeInterval] = [:]
    @State private var artworkScroll = PlaylistArtworkScroll()
    @State private var heroHeight: CGFloat = 340

    private var current: PlaylistMix {
        store.playlists.first { $0.id == playlist.id } ?? playlist
    }

    private var isEditing: Bool { draft != nil }

    private var songsByKey: [String: LocalSong] {
        Dictionary(audio.songs.map { ($0.libraryKey, $0) }, uniquingKeysWith: { first, _ in first })
    }

    var body: some View {
        let current = current
        let songs = songsByKey
        let entries = draft?.entries ?? current.entries
        let sources = Set(entries.compactMap { songs[$0.songKey]?.url })
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let visible = isEditing || search.isEmpty ? entries : entries.filter { entry in
            guard let song = songs[entry.songKey] else { return false }
            return song.title.localizedStandardContains(search) || song.artist.localizedStandardContains(search)
        }

        GeometryReader { viewport in
            playlistList(current, songs: songs, entries: entries, visible: visible, search: search,
                         viewportHeight: viewport.size.height)
                .coordinateSpace(name: "playlistViewport")
                .background(alignment: .top) {
                    artwork(current, songs: songs, viewportHeight: viewport.size.height,
                            safeTop: viewport.safeAreaInsets.top)
                }
                .overlay(alignment: .top) { playlistToolbar }
        }
        .environment(\.colorScheme, .dark)
        .foregroundStyle(.white)
        .background {
            PlayerGlassBackdrop(accent: eraAccent)
                .environment(\.colorScheme, .dark)
                .ignoresSafeArea()
        }
        .onChange(of: isEditing, initial: true) { _, editing in onEditingChanged(editing) }
        .onAppear { onEditingChanged(isEditing) }
        .onDisappear { onEditingChanged(false) }
        .task(id: sources) { await loadDurations(sources) }
        .task(id: selectedPhoto) {
            guard let selectedPhoto, isEditing else { return }
            loadingCover = true
            defer {
                if self.selectedPhoto == selectedPhoto { loadingCover = false }
            }
            do {
                guard let data = try await selectedPhoto.loadTransferable(type: Data.self),
                      let image = PlayerStageBackdrop.thumbnail(from: data) else {
                    if !Task.isCancelled { coverError = "Choose a photo iOS can open." }
                    return
                }
                guard !Task.isCancelled, self.selectedPhoto == selectedPhoto, isEditing else { return }
                newCover = image
            } catch {
                if !Task.isCancelled { coverError = "The selected photo couldn’t be loaded." }
            }
        }
        .alert("Cover Art", isPresented: Binding(
            get: { coverError != nil },
            set: { if !$0 { coverError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(coverError ?? "")
        }
        .sheet(isPresented: $addingSongs) {
            PlaylistSongPicker(playlist: store.binding(for: current), audio: audio)
        }
        .sheet(isPresented: $showingMixer) {
            NavigationStack {
                PlaylistEditor(playlist: store.binding(for: current), audio: audio,
                               onPlay: { showingMixer = false }) { copy in
                    store.playlists.append(copy)
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { showingMixer = false }
                    }
                }
            }
        }
    }

    private func playlistList(_ playlist: PlaylistMix, songs: [String: LocalSong],
                              entries: [PlaylistMix.Entry], visible: [PlaylistMix.Entry],
                              search: String, viewportHeight: CGFloat) -> some View {
        List {
            hero(playlist, songs: songs)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heroHeight = $0 }
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
                .moveDisabled(true)

            if visible.isEmpty {
                if entries.isEmpty && !isEditing {
                    Button("Add Songs", systemImage: "plus.circle") { addingSongs = true }
                        .buttonStyle(PlayerGlassButtonStyle())
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                } else if !search.isEmpty && !isEditing {
                    ContentUnavailableView.search(text: search)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            }

            ForEach(visible) { entry in
                let song = songs[entry.songKey]
                Group {
                    if isEditing {
                        trackRow(song, entry: entry)
                    } else {
                        Button {
                            searching = false
                            audio.playMix(playlist, startingAt: entry.id)
                        } label: {
                            trackRow(song, entry: entry)
                        }
                        .buttonStyle(.plain)
                        .disabled(song == nil)
                    }
                }
                .compositingGroup()
                .visualEffect { content, geometry in
                    let y = geometry.frame(in: .named("playlistViewport")).minY
                    return content.layerEffect(ShaderLibrary.muuzyPlaylistBlur(.float(Float(y)),
                                                                               .float(Float(viewportHeight)), .float(0)),
                                               maxSampleOffset: CGSize(width: 13, height: 13),
                                               isEnabled: y < 100 || y + geometry.size.height > viewportHeight - 86)
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 18, bottom: 4, trailing: 18))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }
            .onMove(perform: isEditing ? moveTracks : nil)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .scrollBounceBehavior(.always)
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            min(heroHeight + 20, geometry.contentOffset.y + geometry.contentInsets.top)
        } action: { _, offset in
            artworkScroll.offset = offset
        }
        .environment(\.editMode, .constant(isEditing ? .active : .inactive))
    }

    private var playlistToolbar: some View {
        HStack(alignment: .center, spacing: 8) {
            Button {
                if isEditing { resetDraft() } else { dismiss() }
            } label: {
                Image(systemName: "chevron.left")
                    .font(.body.weight(.semibold))
                    .frame(width: toolbarControlSize, height: toolbarControlSize)
                    .playerGlassCircle()
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isEditing ? "Cancel Editing" : "Back to Library")
            if isEditing {
                Spacer()
                Button(action: saveDraft) {
                    Label("Save", systemImage: "paintbrush")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12)
                        .frame(height: toolbarControlSize)
                        .playerGlass(cornerRadius: toolbarControlSize / 2, interactive: true, tint: .cyan.opacity(0.20))
                }
                .buttonStyle(.plain)
                .disabled(loadingCover || draft?.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false)
            } else {
                HStack(spacing: 8) {
                    TextField("Search", text: $query)
                        .focused($searching)
                        .submitLabel(.search)
                        .accessibilityLabel("Search playlist")
                    if query.isEmpty {
                        Button { searching = true } label: {
                            Image(systemName: "magnifyingglass")
                        }
                        .accessibilityLabel("Search playlist")
                    } else {
                        Button { query = ""; searching = false } label: {
                            Image(systemName: "xmark.circle.fill")
                        }
                        .accessibilityLabel("Clear search")
                    }
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 12)
                .frame(height: toolbarControlSize)
                .playerGlass(cornerRadius: toolbarControlSize / 2, interactive: true)
                PlayerRoutePicker()
                    .frame(width: toolbarControlSize, height: toolbarControlSize)
                    .playerGlassCircle()
                    .accessibilityLabel("AirPlay")
            }
        }
        .frame(maxWidth: 620)
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private func hero(_ playlist: PlaylistMix, songs: [String: LocalSong]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Spacer(minLength: toolbarControlSize + 70)
            if isEditing {
                TextField("Playlist name", text: Binding(
                    get: { draft?.name ?? "" },
                    set: { draft?.name = $0 }
                ))
                .font(.largeTitle.bold())
                .accessibilityLabel("Playlist name")
                .padding(9)
                .playerGlass(cornerRadius: 12, tint: .white.opacity(0.10))
                PhotosPicker(selection: $selectedPhoto, matching: .images) {
                    if loadingCover {
                        ProgressView().accessibilityLabel("Loading cover art")
                    } else {
                        Text("Change Cover Art")
                    }
                }
                .buttonStyle(PlayerGlassButtonStyle())
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    Text(playlist.name)
                        .font(.largeTitle.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text(summary(playlist, songs: songs))
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.72))
                }
                controls(playlist, hasSongs: playlist.entries.contains { songs[$0.songKey] != nil })
            }
        }
        .frame(maxWidth: 620)
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
        .frame(minHeight: 340, alignment: .bottom)
        .frame(maxWidth: .infinity)
    }

    private func artwork(_ playlist: PlaylistMix, songs: [String: LocalSong],
                         viewportHeight: CGFloat, safeTop: CGFloat) -> some View {
        let first = (draft?.entries ?? playlist.entries).lazy.compactMap { songs[$0.songKey] }.first
        return PlaylistScrollingArtwork(scroll: artworkScroll, heroHeight: heroHeight,
                                        viewportHeight: viewportHeight, safeTop: safeTop) {
            PlaylistCoverArt(url: store.coverURL(playlist.coverID), preview: newCover) {
                if let first {
                    SongArtwork(song: first, online: !audio.offlineMode) { coverPlaceholder }
                } else {
                    coverPlaceholder
                }
            }
        }
    }

    private var coverPlaceholder: some View {
        LinearGradient(colors: [eraAccent.opacity(0.75), Color(red: 0.023, green: 0.029, blue: 0.075)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay(alignment: .top) {
                Image(systemName: "cassette")
                    .font(.system(size: 78, weight: .light))
                    .rotationEffect(.degrees(-25))
                    .foregroundStyle(.white.opacity(0.64))
                    .padding(.top, 64)
            }
    }

    private func controls(_ playlist: PlaylistMix, hasSongs: Bool) -> some View {
        HStack(spacing: 6) {
            glassControl("Add Songs", symbol: "plus", tint: .cyan.opacity(0.32)) { addingSongs = true }
            glassControl("Edit Mix", symbol: "waveform.path") { showingMixer = true }
            glassControl("Shuffle", symbol: "shuffle") {
                var shuffled = playlist
                shuffled.entries.shuffle()
                audio.playMix(shuffled)
            }
            .disabled(!hasSongs)
            Menu {
                Picker("Repeat", selection: $audio.repeatMode) {
                    ForEach(RepeatMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
            } label: {
                glassIcon(audio.repeatMode.symbol, tint: audio.repeatMode == .off ? nil : .cyan.opacity(0.30))
            }
            .accessibilityLabel("Repeat")
            .accessibilityValue(audio.repeatMode.rawValue)
            glassControl("Edit Playlist", symbol: "paintbrush") {
                searching = false
                draft = playlist
            }
            Spacer(minLength: 2)
            let playing = audio.isPlayingMix(playlist.id) && audio.isPlaying
            Button {
                if audio.isPlayingMix(playlist.id) { audio.togglePlayback() } else { audio.playMix(playlist) }
            } label: {
                Image(systemName: playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 25, weight: .bold))
                    .frame(width: 62, height: 62)
                    .playerGlassCircle(tint: .white.opacity(0.19))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(playing ? "Pause Playlist" : "Play Playlist")
            .disabled(!hasSongs)
        }
    }

    private func glassControl(_ name: String, symbol: String, tint: Color? = nil,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            glassIcon(symbol, tint: tint)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
    }

    private func glassIcon(_ symbol: String, tint: Color?) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 16, weight: .semibold))
            .frame(width: 36, height: 36)
            .playerGlassCircle(tint: tint ?? .white.opacity(0.10))
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }

    private func trackRow(_ song: LocalSong?, entry: PlaylistMix.Entry) -> some View {
        let playing = audio.isPlayingMix(playlist.id) && audio.isPlaying
            && audio.currentQueueEntryID == entry.id
        return HStack(spacing: 11) {
            ZStack {
                if let song {
                    SongArtwork(song: song, online: !audio.offlineMode) { trackPlaceholder }
                } else {
                    trackPlaceholder
                }
                if playing {
                    Color.black.opacity(0.50)
                    Image(systemName: "waveform")
                        .foregroundStyle(.cyan)
                }
            }
            .frame(width: 43, height: 43)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(song?.title ?? "Unavailable song").font(.body.weight(.semibold))
                if let song {
                    Text(song.artist).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(playing ? .isSelected : [])
    }

    private var trackPlaceholder: some View {
        Image(systemName: "music.note")
            .font(.subheadline)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.white.opacity(0.17))
    }

    private func summary(_ playlist: PlaylistMix, songs: [String: LocalSong]) -> String {
        let count = playlist.entries.count
        let label = count == 1 ? "1 song" : "\(count) songs"
        let lengths = playlist.entries.compactMap { songs[$0.songKey].flatMap { durations[$0.url] } }
        guard count > 0, lengths.count == count else { return label }
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.hour, .minute, .second]
        formatter.maximumUnitCount = 2
        formatter.unitsStyle = .abbreviated
        guard let time = formatter.string(from: lengths.reduce(0, +)) else { return label }
        return "\(label) · \(time)"
    }

    private func loadDurations(_ sources: Set<URL>) async {
        var known = durations.filter { sources.contains($0.key) }
        for url in sources where known[url] == nil && url.isFileURL {
            guard !Task.isCancelled else { return }
            let asset = AVURLAsset(url: url)
            if let seconds = (try? await asset.load(.duration))?.seconds, seconds.isFinite, seconds > 0 {
                known[url] = seconds
            }
        }
        if !Task.isCancelled { durations = known }
    }

    private func moveTracks(from offsets: IndexSet, to destination: Int) {
        draft?.entries.move(fromOffsets: offsets, toOffset: destination)
    }

    private func saveDraft() {
        guard var edited = draft, let index = store.playlists.firstIndex(where: { $0.id == edited.id }) else { return }
        edited.name = edited.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !edited.name.isEmpty, !loadingCover else { return }
        let oldCover = edited.coverID
        if let newCover {
            do {
                guard let data = newCover.jpegData(compressionQuality: 0.87) else {
                    coverError = "The selected photo couldn’t be prepared."
                    return
                }
                edited.coverID = try store.saveCover(data)
            } catch {
                coverError = "The playlist cover couldn’t be saved."
                return
            }
        }
        store.playlists[index] = edited
        store.removeUnusedCover(oldCover)
        resetDraft()
    }

    private func resetDraft() {
        draft = nil
        selectedPhoto = nil
        newCover = nil
        loadingCover = false
    }
}

private final class PlaylistArtworkScroll: ObservableObject {
    @Published var offset: CGFloat = 0
}

private struct PlaylistScrollingArtwork<Artwork: View>: View {
    @ObservedObject var scroll: PlaylistArtworkScroll
    let heroHeight: CGFloat
    let viewportHeight: CGFloat
    let safeTop: CGFloat
    @ViewBuilder let cover: () -> Artwork

    var body: some View {
        if scroll.offset < heroHeight {
            let y = -max(0, scroll.offset) - safeTop
            let height = heroHeight + max(0, -scroll.offset) + safeTop
            cover()
                .frame(height: height)
                .compositingGroup()
                .layerEffect(ShaderLibrary.muuzyPlaylistBlur(.float(Float(y)), .float(Float(viewportHeight)),
                                                             .float(Float(height))),
                             maxSampleOffset: CGSize(width: 13, height: 13))
                .offset(y: y)
                .allowsHitTesting(false)
        }
    }
}

private struct PlaylistEditor: View {
    @Binding var playlist: PlaylistMix
    @ObservedObject var audio: AudioLibrary
    var onPlay: () -> Void
    var onCopy: (PlaylistMix) -> Void

    @State private var addSongs = false
    @State private var editing: TransitionSelection?
    @State private var export: Task<URL, Error>?
    @State private var exportProgress = 0.0
    @State private var exportMessage: String?
    @State private var arrange: Task<[Int], Error>?

    private struct TransitionSelection: Identifiable {
        let pair: PlaylistMix.Pair
        let first: LocalSong
        let second: LocalSong
        var id: PlaylistMix.Pair { pair }
    }

    var body: some View {
        List {
            Section {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), spacing: 10)], spacing: 10) {
                    Button("Play Mix", systemImage: "play.fill") {
                        audio.playMix(playlist)
                        onPlay()
                    }
                    .disabled(!playlist.entries.contains { song(for: $0) != nil })
                    Button("Add Songs", systemImage: "plus") {
                        addSongs = true
                    }
                }
                .buttonStyle(PlayerGlassButtonStyle(tint: .accentColor.opacity(0.13)))
                if let arrange {
                    ProgressView("Analyzing tempo and key…")
                    Button("Cancel Reorder", role: .cancel) { arrange.cancel() }
                }
            }
            Section("Track order") {
                ForEach(playlist.entries) { entry in
                    Button {
                        audio.playMix(playlist, startingAt: entry.id)
                        onPlay()
                    } label: {
                        if let song = song(for: entry) {
                            HStack(spacing: 10) {
                                SongArtwork(song: song, online: !audio.offlineMode) {
                                    Image(systemName: "music.note")
                                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                                        .background(Color.accentColor.opacity(0.14))
                                }
                                .frame(width: 38, height: 38)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .accessibilityHidden(true)
                                VStack(alignment: .leading) {
                                    Text(song.title).font(.subheadline.weight(.semibold))
                                    Text(song.artist).font(.caption).foregroundStyle(.secondary)
                                }
                                .lineLimit(1)
                            }
                        } else {
                            Text("Unavailable song")
                        }
                    }
                    .disabled(song(for: entry) == nil)
                }
                .onMove { playlist.entries.move(fromOffsets: $0, toOffset: $1) }
                .onDelete { offsets in
                    let removed = Set(offsets.map { playlist.entries[$0].id })
                    playlist.entries.remove(atOffsets: offsets)
                    playlist.transitions = playlist.transitions.filter {
                        !removed.contains($0.key.outgoing) && !removed.contains($0.key.incoming)
                    }
                }
            }
            Section("Transitions") {
                if transitions.isEmpty {
                    Text("Add at least two songs to edit a transition.")
                        .foregroundStyle(.secondary)
                }
                ForEach(transitions) { selection in
                    Button {
                        editing = selection
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(selection.first.title) → \(selection.second.title)")
                            let settings = playlist.transitions[selection.pair] ?? MixTransition()
                            Text(settings.automatic ? "Auto crossfade" : settings.curve.rawValue)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section("Audio Copy") {
                if let export {
                    ProgressView("Rendering mix…", value: exportProgress)
                    Button("Cancel Render", role: .cancel) { export.cancel() }
                } else {
                    Button("Render to Library", systemImage: "waveform") { renderCopy() }
                        .disabled(playlist.entries.isEmpty || playlist.entries.contains { song(for: $0)?.url.isFileURL != true })
                }
                if let exportMessage { Text(exportMessage).font(.footnote).foregroundStyle(.secondary) }
            }
        }
        .glassListBackground()
        .navigationTitle(playlist.name)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu("Mix Options", systemImage: "ellipsis.circle") {
                    Button("Make Editable Copy", systemImage: "plus.square.on.square") {
                        let copy = playlist.editableCopy()
                        onCopy(copy)
                        exportMessage = "Saved \(copy.name) in Playlist Mix."
                    }
                    Button("Reorder by Tempo & Key", systemImage: "arrow.up.arrow.down") { arrangeByTempoAndKey() }
                        .disabled(arrange != nil || playlist.entries.count < 3
                                  || playlist.entries.contains { song(for: $0)?.url.isFileURL != true })
                }
            }
            ToolbarItem(placement: .primaryAction) { EditButton() }
        }
        .sheet(isPresented: $addSongs) { PlaylistSongPicker(playlist: $playlist, audio: audio) }
        .sheet(item: $editing) { selection in
            TransitionEditor(first: selection.first, second: selection.second, audio: audio,
                             settings: Binding(
                                get: { playlist.transitions[selection.pair] ?? MixTransition() },
                                set: { playlist.transitions[selection.pair] = $0 }
                             ))
        }
    }

}

private struct PlaylistSongPicker: View {
    @Binding var playlist: PlaylistMix
    @ObservedObject var audio: AudioLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var songQuery = ""

    var body: some View {
        let addedKeys = Set(playlist.entries.map(\.songKey))
        let matches = audio.songs.filter {
            songQuery.isEmpty || $0.title.localizedStandardContains(songQuery)
                || $0.artist.localizedStandardContains(songQuery)
        }
        return NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), spacing: 12)], spacing: 12) {
                    ForEach(matches) { song in
                        let added = addedKeys.contains(song.libraryKey)
                        Button {
                            guard !playlist.entries.contains(where: { $0.songKey == song.libraryKey }) else { return }
                            playlist.entries.append(.init(songKey: song.libraryKey))
                        } label: {
                            MixGridTile(title: song.title, subtitle: song.artist, symbol: "music.note",
                                        song: song, online: !audio.offlineMode, added: added)
                        }
                        .buttonStyle(.plain)
                        .disabled(added)
                    }
                }
                .frame(maxWidth: 620)
                .padding(16)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .overlay {
                if audio.songs.isEmpty {
                    ContentUnavailableView("No downloaded songs", systemImage: "music.note",
                                           description: Text("Download music in Search or import audio in Library."))
                } else if matches.isEmpty {
                    ContentUnavailableView.search(text: songQuery)
                }
            }
            .searchable(text: $songQuery, prompt: "Search songs or artists")
            .navigationTitle("Add Songs")
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}

extension PlaylistEditor {
    private func arrangeByTempoAndKey() {
        let initial = playlist.entries
        let urls = initial.compactMap { song(for: $0)?.url }
        guard urls.count == initial.count else { return }
        exportMessage = nil
        let worker = Task.detached(priority: .userInitiated) { try MixAnalysis.compatibleOrder(urls) }
        arrange = worker
        Task { @MainActor in
            defer { arrange = nil }
            do {
                let order = try await worker.value
                guard playlist.entries.map(\.id) == initial.map(\.id) else {
                    exportMessage = "Track order changed while analyzing. Try reordering again."
                    return
                }
                playlist.entries = order.map { initial[$0] }
                exportMessage = "Applied the suggested order."
            } catch is CancellationError {
                exportMessage = "Reorder canceled."
            } catch {
                exportMessage = "Couldn’t analyze all tracks. \(error.localizedDescription)"
            }
        }
    }

    private func renderCopy() {
        let urls = playlist.entries.compactMap { song(for: $0)?.url }
        guard !urls.isEmpty, urls.count == playlist.entries.count else { return }
        let transitions = zip(playlist.entries, playlist.entries.dropFirst()).map { outgoing, incoming in
            playlist.transitions[.init(outgoing: outgoing.id, incoming: incoming.id)] ?? MixTransition()
        }
        let name = "\(playlist.name) Mix"
        exportProgress = 0
        exportMessage = nil
        let worker = Task.detached(priority: .userInitiated) {
            try MixRender.render(urls: urls, transitions: transitions) { fraction in
                Task { @MainActor in exportProgress = fraction }
            }
        }
        export = worker
        Task { @MainActor in
            defer { export = nil }
            do {
                let url = try await worker.value
                defer { try? FileManager.default.removeItem(at: url) }
                try audio.saveRenderedMix(url, name: name)
                exportMessage = "Saved \(name) in Library → Downloads."
            } catch is CancellationError {
                exportMessage = "Render canceled."
            } catch {
                exportMessage = "Couldn’t render the mix. \(error.localizedDescription)"
            }
        }
    }

    private func song(for entry: PlaylistMix.Entry) -> LocalSong? {
        audio.songs.first { $0.libraryKey == entry.songKey }
    }

    private var transitions: [TransitionSelection] {
        let available = playlist.entries.compactMap { entry in
            song(for: entry).map { (entry.id, $0) }
        }
        return zip(available, available.dropFirst()).map { outgoing, incoming in
            TransitionSelection(pair: .init(outgoing: outgoing.0, incoming: incoming.0),
                                first: outgoing.1, second: incoming.1)
        }
    }
}

private struct TransitionEditor: View {
    let first: LocalSong
    let second: LocalSong
    @ObservedObject var audio: AudioLibrary
    @Binding var settings: MixTransition

    @Environment(\.dismiss) private var dismiss
    @State private var draft: MixTransition
    @State private var firstAnalysis: MixAnalysis?
    @State private var secondAnalysis: MixAnalysis?
    @State private var previewID: UUID?
    @State private var panel = Panel.trim
    @State private var snap = false
    @State private var dragStart: Double?

    private enum Panel: String, CaseIterable, Identifiable {
        case trim = "Trim", volume = "Volume", eq = "EQ", effects = "Effects", tempo = "Tempo"
        var id: Self { self }
    }

    private let outgoingColor = Color(red: 0.96, green: 0.60, blue: 0.32)
    private let incomingColor = Color(red: 0.52, green: 0.79, blue: 0.91)

    init(first: LocalSong, second: LocalSong, audio: AudioLibrary, settings: Binding<MixTransition>) {
        self.first = first
        self.second = second
        self.audio = audio
        self._settings = settings
        self._draft = State(initialValue: settings.wrappedValue)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    trackStrip(first, analysis: firstAnalysis, role: "Outgoing", color: outgoingColor)
                    timeline
                    trackStrip(second, analysis: secondAnalysis, role: "Incoming", color: incomingColor)
                    HStack {
                        Button(action: preview) {
                            Label(isPreviewing ? "Stop Preview" : "Preview Handoff",
                                  systemImage: isPreviewing ? "stop.fill" : "play.fill")
                        }
                        .buttonStyle(PlayerGlassButtonStyle(tint: .white.opacity(0.1)))
                        Spacer()
                        Menu {
                            ForEach([1, 2, 4, 8], id: \.self) { bars in
                                Button(bars == 1 ? "1 bar" : "\(bars) bars") {
                                    customize()
                                    if draft.curve == .cut { draft.curve = .equalPower }
                                    draft.duration = min(Double(bars * 4) * 60 / outgoingBPM, 32)
                                }
                            }
                        } label: {
                            Label(draft.overlap.formatted(.number.precision(.fractionLength(1))) + " s",
                                  systemImage: "metronome")
                                .font(.subheadline.monospacedDigit())
                                .padding(9)
                                .playerGlass(cornerRadius: 16, interactive: true)
                        }
                        .accessibilityLabel("Overlap length in bars")
                    }
                    presets
                    Picker("Transition controls", selection: $panel) {
                        ForEach(Panel.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    panelControls
                        .padding(13)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
                }
                .frame(maxWidth: 620)
                .padding(16)
                .frame(maxWidth: .infinity)
            }
            .background { Color(red: 0.08, green: 0.10, blue: 0.14).ignoresSafeArea() }
            .navigationTitle("Transition Studio")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { settings = draft; dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
        .task {
            async let outgoing = analyze(first.url)
            async let incoming = analyze(second.url)
            (firstAnalysis, secondAnalysis) = await (outgoing, incoming)
        }
        .onDisappear { if let previewID { audio.endPreview(previewID) } }
    }

    private var isPreviewing: Bool {
        previewID.map { audio.isPlayingMix($0) && audio.isPlaying } ?? false
    }

    private var outgoingBPM: Double { draft.matchTempo ? draft.outgoingBPM : (firstAnalysis?.bpm ?? draft.outgoingBPM) }
    private var incomingBPM: Double { draft.matchTempo ? draft.incomingBPM : (secondAnalysis?.bpm ?? draft.incomingBPM) }
    private var effectiveOverlap: Double {
        guard let a = firstAnalysis, let b = secondAnalysis else { return draft.overlap }
        return draft.overlapLength(outgoing: draft.outgoingEnd(in: a.duration),
                                   incoming: (b.duration - draft.incomingStart(in: b.duration)) / Double(draft.tempoRate))
    }
    private var flank: Double { max(3, effectiveOverlap * 0.45) }

    private func preview() {
        let wasPlaying = isPreviewing
        if let previewID { audio.endPreview(previewID) }
        previewID = nil
        if wasPlaying { return }
        let outgoing = PlaylistMix.Entry(songKey: first.libraryKey)
        let incoming = PlaylistMix.Entry(songKey: second.libraryKey)
        let copy = PlaylistMix(name: "Transition Preview", entries: [outgoing, incoming],
                               transitions: [.init(outgoing: outgoing.id, incoming: incoming.id): draft])
        previewID = copy.id
        audio.playMix(copy, preview: true)
    }

    private var presets: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 7) {
                ForEach(MixPreset.allCases) { preset in
                    Button(preset.rawValue) { preset.apply(to: &draft) }
                        .buttonStyle(PlayerGlassButtonStyle(tint: preset == .auto && draft.automatic ? incomingColor.opacity(0.28) : nil))
                }
            }
            .padding(.vertical, 3)
        }
        .scrollIndicators(.hidden)
        .accessibilityLabel("Transition presets")
    }

    @ViewBuilder private var panelControls: some View {
        VStack(alignment: .leading, spacing: 9) {
            switch panel {
            case .trim:
                slider("Overlap", value: $draft.duration, range: 0.25...32, step: 0.25, suffix: "s")
                    .disabled(draft.curve == .cut && !draft.automatic)
                slider("Trim outgoing tail", value: Binding(get: { draft.tail }, set: { setCue($0, incoming: false) }),
                       range: 0...120, step: 0.1, suffix: "s")
                slider("Incoming cue", value: Binding(get: { draft.cue }, set: { setCue($0, incoming: true) }),
                       range: 0...120, step: 0.1, suffix: "s")
                Toggle("Snap cues to beats", isOn: $snap)
                    .disabled(firstAnalysis?.beatOffset == nil && secondAnalysis?.beatOffset == nil)
            case .volume:
                Picker("Curve", selection: Binding(get: { draft.curve }, set: { customize(); draft.curve = $0 })) {
                    ForEach(MixCurve.allCases) { Text($0.rawValue).tag($0) }
                }
                slider("Outgoing gain", value: channel(\.gain, incoming: false), range: -12...9, step: 0.5, suffix: "dB")
                slider("Incoming gain", value: channel(\.gain, incoming: true), range: -12...9, step: 0.5, suffix: "dB")
            case .eq:
                Text("Outgoing EQ").font(.subheadline.bold()).foregroundStyle(outgoingColor)
                equalizer(incoming: false)
                Divider()
                Text("Incoming EQ").font(.subheadline.bold()).foregroundStyle(incomingColor)
                equalizer(incoming: true)
            case .effects:
                Picker("Filter", selection: Binding(get: { draft.effect ?? .none }, set: { customize(); draft.effect = $0 })) {
                    ForEach(MixEffect.allCases) { Text($0.rawValue).tag($0) }
                }
                slider("Intensity", value: Binding(get: { draft.effectStrength ?? 1 }, set: { draft.effectStrength = $0 }),
                       range: 0...1, step: 0.05, suffix: "×")
            case .tempo:
                Toggle("Match Tempo", isOn: $draft.matchTempo)
                Stepper("Outgoing · \(Int(draft.outgoingBPM)) BPM", value: $draft.outgoingBPM, in: 50...220)
                Stepper("Incoming · \(Int(draft.incomingBPM)) BPM", value: $draft.incomingBPM, in: 50...220)
                if let outgoing = firstAnalysis?.bpm, let incoming = secondAnalysis?.bpm {
                    Button("Use Estimated Tempo") {
                        draft.outgoingBPM = outgoing
                        draft.incomingBPM = incoming
                        draft.matchTempo = true
                    }
                    .buttonStyle(PlayerGlassButtonStyle())
                }
            }
        }
    }

    private func equalizer(incoming: Bool) -> some View {
        ForEach([("Bass", \MixChannel.bass), ("Mid", \MixChannel.mid), ("Treble", \MixChannel.treble)], id: \.0) { name, key in
            slider(name, value: channel(key, incoming: incoming), range: -12...9, step: 1, suffix: "dB")
        }
    }

    private func channel(_ key: WritableKeyPath<MixChannel, Double>, incoming: Bool) -> Binding<Double> {
        Binding {
            ((incoming ? draft.incoming : draft.outgoing) ?? MixChannel())[keyPath: key]
        } set: { value in
            var shape = (incoming ? draft.incoming : draft.outgoing) ?? MixChannel()
            shape[keyPath: key] = value
            if incoming { draft.incoming = shape }
            else { draft.outgoing = shape }
        }
    }

    private func slider(_ label: String, value: Binding<Double>, range: ClosedRange<Double>,
                        step: Double, suffix: String) -> some View {
        VStack(spacing: 3) {
            HStack {
                Text(label)
                Spacer()
                Text(value.wrappedValue.formatted(.number.precision(.fractionLength(0...2))) + " " + suffix)
                    .foregroundStyle(.secondary).monospacedDigit()
            }
            .font(.subheadline)
            Slider(value: Binding(get: { min(max(value.wrappedValue, range.lowerBound), range.upperBound) },
                                  set: { customize(); value.wrappedValue = $0 }), in: range, step: step)
                .accessibilityLabel(label)
        }
    }

    private func customize() { draft.automatic = false }

    private func trackStrip(_ song: LocalSong, analysis: MixAnalysis?, role: String, color: Color) -> some View {
        HStack(spacing: 11) {
            SongArtwork(song: song, online: false) {
                Image(systemName: "music.note").frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(color.opacity(0.15))
            }
            .frame(width: 44, height: 44)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(role.uppercased()).font(.caption2.weight(.bold)).foregroundStyle(color)
                Text(song.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(song.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 2) {
                if let bpm = analysis?.bpm { Text("\(Int(bpm)) BPM") }
                if let key = analysis?.key { Text(key).foregroundStyle(.secondary) }
            }
            .font(.caption.monospacedDigit())
        }
        .padding(9)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 13))
    }

    private var timeline: some View {
        VStack(spacing: 2) {
            waveform(analysis: firstAnalysis, incoming: false)
            waveform(analysis: secondAnalysis, incoming: true)
        }
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private func waveform(analysis: MixAnalysis?, incoming: Bool) -> some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let span = 2 * flank + effectiveOverlap
            let marker = width * CGFloat((incoming ? flank : flank + effectiveOverlap) / span)
            let color = incoming ? incomingColor : outgoingColor
            Canvas { context, size in
                let overlapStart = width * CGFloat(flank / span)
                let overlapEnd = width * CGFloat((flank + effectiveOverlap) / span)
                context.fill(Path(CGRect(x: overlapStart, y: 0, width: overlapEnd - overlapStart, height: size.height)),
                             with: .color(color.opacity(0.10)))
                drawWaveform(context, size: size, analysis: analysis, incoming: incoming, color: color)
                var envelope = Path()
                if effectiveOverlap > 0 {
                    for i in 0...36 {
                        let p = Double(i) / 36
                        let automation = draft.automation(at: p)
                        let volume = min(1.13, CGFloat(incoming ? automation.incomingGain : automation.outgoingGain))
                        let x = overlapStart + (overlapEnd - overlapStart) * CGFloat(p)
                        let y = size.height * (1 - volume * 0.73) - 5
                        let point = CGPoint(x: x, y: y)
                        if i == 0 { envelope.move(to: point) }
                        else { envelope.addLine(to: point) }
                    }
                    context.stroke(envelope, with: .color(.white.opacity(0.87)), lineWidth: 1.6)
                }
            }
            .background(Color(red: 0.11, green: 0.14, blue: 0.18))
            .accessibilityHidden(true)
            if analysis != nil {
                ZStack {
                    Rectangle().fill(color.opacity(0.88)).frame(width: 2)
                    Image(systemName: incoming ? "arrow.right.to.line.compact" : "arrow.left.to.line.compact")
                        .font(.caption2.weight(.bold)).padding(5)
                        .background(color, in: RoundedRectangle(cornerRadius: 4))
                        .foregroundStyle(.black.opacity(0.75))
                }
                .frame(width: 44, height: geometry.size.height)
                .contentShape(Rectangle())
                .position(x: min(max(marker, 12), width - 12), y: geometry.size.height / 2)
                .gesture(DragGesture().onChanged { movement in
                    if dragStart == nil { dragStart = incoming ? draft.cue : draft.tail }
                    let delta = Double(movement.translation.width / max(width, 1)) * span
                    setCue((dragStart ?? 0) + (incoming ? delta : -delta), incoming: incoming)
                }.onEnded { _ in dragStart = nil })
                .accessibilityLabel(incoming ? "Incoming cue" : "Outgoing trim")
                .accessibilityAdjustableAction { increment in
                    let delta: Double
                    switch increment {
                    case .increment: delta = 0.1
                    case .decrement: delta = -0.1
                    @unknown default: return
                    }
                    setCue((incoming ? draft.cue : draft.tail) + delta, incoming: incoming)
                }
            }
        }
        .frame(height: 107)
    }

    private func drawWaveform(_ context: GraphicsContext, size: CGSize, analysis: MixAnalysis?, incoming: Bool, color: Color) {
        guard let analysis, !analysis.waveform.isEmpty, analysis.duration > 0 else { return }
        let overlap = effectiveOverlap
        let span = 2 * flank + overlap
        let rate = incoming ? Double(draft.tempoRate) : 1
        let anchor = incoming ? draft.incomingStart(in: analysis.duration)
                              : draft.outgoingEnd(in: analysis.duration) - overlap
        let beat = 60 / (incoming ? incomingBPM : outgoingBPM)
        if let phase = analysis.beatOffset {
            let startTime = anchor - flank * rate
            let firstBeat = Int(floor((startTime - phase) / beat))
            let count = min(Int(span * rate / beat) + 2, 160)
            for i in firstBeat..<(firstBeat + count) {
                let offset = ((phase + Double(i) * beat - anchor) / rate + flank) / span
                if offset >= 0, offset <= 1 {
                    let rect = CGRect(x: size.width * CGFloat(offset), y: 0,
                                      width: i.isMultiple(of: 4) ? 1.1 : 0.5, height: size.height)
                    context.fill(Path(rect), with: .color(.white.opacity(i.isMultiple(of: 4) ? 0.20 : 0.09)))
                }
            }
        }
        let samples = 160
        for i in 0..<samples {
            let time = span * Double(i) / Double(samples) - flank
            let position = anchor + time * rate
            guard position >= 0, position < analysis.duration else { continue }
            let index = min(Int(position / analysis.duration * Double(analysis.waveform.count)), analysis.waveform.count - 1)
            let peak = Double(analysis.waveform[index])
            let height = max(2, CGFloat(pow(peak, 0.66)) * size.height * 0.8)
            let stride = size.width / CGFloat(samples)
            let rect = CGRect(x: stride * CGFloat(i), y: (size.height - height) / 2,
                              width: max(1, stride - 0.65), height: height)
            let trimmed = incoming ? time < 0 : time > overlap
            context.fill(Path(roundedRect: rect, cornerRadius: 0.7), with: .color(color.opacity(trimmed ? 0.25 : 0.88)))
        }
    }

    private func setCue(_ value: Double, incoming: Bool) {
        customize()
        let analysis = incoming ? secondAnalysis : firstAnalysis
        var result = min(max(value, 0), min(120, max((analysis?.duration ?? 120) - 0.25, 0)))
        if snap, let analysis, let phase = analysis.beatOffset {
            let beat = 60 / (incoming ? incomingBPM : outgoingBPM)
            let time = incoming ? result : analysis.duration - result
            let snapped = phase + ((time - phase) / beat).rounded() * beat
            result = min(max(incoming ? snapped : analysis.duration - snapped, 0), min(120, max(analysis.duration - 0.25, 0)))
        }
        if incoming { draft.cue = result }
        else { draft.tail = result }
    }

    private func analyze(_ url: URL) async -> MixAnalysis? {
        guard url.isFileURL else { return nil }
        let analysis = Task.detached(priority: .userInitiated) { try? MixAnalysis.read(url) }
        return await withTaskCancellationHandler {
            await analysis.value
        } onCancel: {
            analysis.cancel()
        }
    }
}
