import SwiftUI

struct QueuePlacementMenu: View {
    let title: String
    let add: (QueuePlacement) -> Void

    var body: some View {
        Menu {
            ForEach(QueuePlacement.allCases) { placement in
                Button(placement.rawValue, systemImage: placement.symbol) { add(placement) }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.subheadline.weight(.semibold))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Queue options for \(title)")
    }
}

struct PlaybackQueueView: View {
    private static let compactDetent = PresentationDetent.fraction(0.55)

    @ObservedObject var audio: AudioLibrary
    let tint: Color
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var searchFocused: Bool
    @State private var search = ""
    @State private var detent = Self.compactDetent

    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Queue")
                    .font(.system(.title2, design: .rounded, weight: .heavy))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                queueOptions
            }
            .padding(.leading, 6)

            if let song = audio.selected {
                currentSong(song)
            }

            queueContent

            searchBar
        }
        .frame(maxWidth: 560, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .presentationDetents([Self.compactDetent, .large], selection: $detent)
        .presentationDragIndicator(.visible)
        .presentationContentInteraction(.scrolls)
        .onChange(of: searchFocused) { _, focused in
            if focused { detent = .large }
        }
        .accessibilityAction(.escape) { dismiss() }
    }

    private var queueOptions: some View {
        Menu {
            Picker("Repeat", selection: $audio.repeatMode) {
                ForEach(RepeatMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            Toggle("AutoMix", isOn: $audio.autoMix)
            Button("Stop Playback", systemImage: "stop.fill") { audio.stopPlayback() }
                .disabled(audio.selected == nil)
            Divider()
            Button("Close Queue", systemImage: "chevron.down") { dismiss() }
        } label: {
            Image(systemName: "ellipsis")
                .font(.headline.weight(.semibold))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Queue settings")
    }

    private func currentSong(_ song: LocalSong) -> some View {
        Button {
            audio.togglePlayback()
        } label: {
            HStack(spacing: 8) {
                songLabel(song)
                Image(systemName: audio.isPlaying ? "waveform" : "play.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(colorScheme == .dark ? tint : .purple)
                    .frame(width: 44, height: 44)
                    .accessibilityHidden(true)
            }
            .padding(8)
            .background(.primary.opacity(0.09), in: RoundedRectangle(cornerRadius: 16))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(audio.isPlaying ? "Pause current song" : "Play current song")
    }

    private var queueContent: some View {
        let upcoming = audio.upNext.filter { matches($0.song) }
        let library = query.isEmpty ? [] : audio.songs.filter(matches)
        return List {
            Group {
                sectionTitle("Next in queue")
                if upcoming.isEmpty {
                    Text(query.isEmpty ? "Search below to add songs from your library." : "No matching songs in the queue.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                }
                ForEach(upcoming) { entry in
                    upcomingRow(entry)
                }

                if !query.isEmpty {
                    sectionTitle("Add from Library")
                        .padding(.top, 10)
                    if library.isEmpty {
                        Text("No matching songs in your library.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                    }
                    ForEach(library) { song in
                        HStack(spacing: 8) {
                            songLabel(song)
                            QueuePlacementMenu(title: song.title) { placement in
                                audio.enqueue(song, at: placement)
                                search = ""
                                searchFocused = false
                            }
                        }
                        .padding(.leading, 8)
                    }
                }
            }
            .listRowInsets(EdgeInsets(top: 3, leading: 0, bottom: 3, trailing: 0))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .environment(\.defaultMinListRowHeight, 0)
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .accessibilityAddTraits(.isHeader)
    }

    private func upcomingRow(_ entry: PlaybackQueue.Entry) -> some View {
        HStack(spacing: 8) {
            Button {
                audio.playQueued(entry.id)
            } label: {
                songLabel(entry.song)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Play this song now")

            Menu {
                Button("Move to Next", systemImage: QueuePlacement.next.symbol) {
                    audio.moveQueued(entry.id, to: .next)
                }
                Button("Move to End", systemImage: QueuePlacement.end.symbol) {
                    audio.moveQueued(entry.id, to: .end)
                }
                Button("Remove", systemImage: "trash", role: .destructive) {
                    audio.removeFromQueue(entry.id)
                }
            } label: {
                Image(systemName: "text.line.first.and.arrowtriangle.forward")
                    .font(.footnote.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Queue options for \(entry.song.title)")
        }
        .padding(.leading, 8)
        .swipeActions(edge: .leading) {
            Button("Play Next", systemImage: QueuePlacement.next.symbol) {
                audio.moveQueued(entry.id, to: .next)
            }
            .tint(.indigo)
        }
        .swipeActions(edge: .trailing) {
            Button("Remove", systemImage: "trash", role: .destructive) {
                audio.removeFromQueue(entry.id)
            }
        }
    }

    private func songLabel(_ song: LocalSong) -> some View {
        HStack(spacing: 9) {
            SongArtwork(song: song, online: !audio.offlineMode) {
                Image(systemName: "music.note")
                    .font(.body.weight(.medium))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.primary.opacity(0.12))
            }
            .frame(width: 44, height: 44)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(song.title)
                    .font(.headline)
                    .lineLimit(1)
                Text(song.artist)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            TextField("Search songs", text: $search)
                .font(.subheadline)
                .focused($searchFocused)
                .submitLabel(.search)
                .onSubmit { searchFocused = false }

            if search.isEmpty {
                Button { searchFocused = true } label: {
                    Image(systemName: "magnifyingglass")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Search songs")
                .foregroundStyle(.secondary)
            } else {
                Button { search = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
                .foregroundStyle(.secondary)
            }
        }
        .padding(.leading, 15)
        .padding(.trailing, 3)
        .frame(minHeight: 48)
        .playerGlass(cornerRadius: 24, interactive: true)
    }

    private func matches(_ song: LocalSong) -> Bool {
        query.isEmpty || song.title.localizedStandardContains(query) || song.artist.localizedStandardContains(query)
    }
}

struct SongSwipeActions: ViewModifier {
    @ObservedObject var audio: AudioLibrary
    let song: LocalSong
    @State private var confirmingDelete = false

    func body(content: Content) -> some View {
        content
            .swipeActions(edge: .leading) {
                if song.url.isFileURL || !audio.offlineMode {
                    Button("Add to Queue", systemImage: "text.badge.plus") {
                        audio.enqueue(song, at: .end)
                    }
                    .tint(.indigo)
                }
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                if song.url.isFileURL {
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        confirmingDelete = true
                    }
                }
            }
            .confirmationDialog("Delete \(song.title)?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button("Delete from iPhone", role: .destructive) { audio.deleteSong(song) }
                Button("Cancel", role: .cancel) {}
            }
    }
}
