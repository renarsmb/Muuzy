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
    @ObservedObject var audio: AudioLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var addingSongs = false

    var body: some View {
        NavigationStack {
            List {
                if let song = audio.selected {
                    Section("Now Playing") {
                        songLabel(song)
                    }
                }
                Section("Up Next") {
                    if audio.upNext.isEmpty {
                        Text("Add songs from your library or from a release in Search.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(audio.upNext) { entry in
                        Button {
                            audio.playQueued(entry.id)
                        } label: {
                            songLabel(entry.song)
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button("Remove", systemImage: "trash", role: .destructive) {
                                audio.removeFromQueue(entry.id)
                            }
                        }
                        .accessibilityAction(named: Text("Remove from queue")) {
                            audio.removeFromQueue(entry.id)
                        }
                    }
                }
                Section {
                    Picker("Repeat", selection: $audio.repeatMode) {
                        ForEach(RepeatMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    Toggle("AutoMix", isOn: $audio.autoMix)
                    Button("Stop Playback", systemImage: "stop.fill") { audio.stopPlayback() }
                        .disabled(audio.selected == nil)
                } footer: {
                    Text("AutoMix crossfades between songs stored on this iPhone.")
                }
            }
            .glassListBackground()
            .navigationTitle("Queue")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Add Songs", systemImage: "plus") { addingSongs = true }
                        .disabled(audio.songs.isEmpty)
                }
            }
            .navigationDestination(isPresented: $addingSongs) {
                List(audio.songs) { song in
                    HStack {
                        songLabel(song)
                        Spacer(minLength: 0)
                        QueuePlacementMenu(title: song.title) { audio.enqueue(song, at: $0) }
                    }
                }
                .glassListBackground()
                .navigationTitle("Add Songs")
                .navigationBarTitleDisplayMode(.inline)
            }
        }
    }

    private func songLabel(_ song: LocalSong) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(song.title).font(.headline).lineLimit(1)
            Text(song.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}
