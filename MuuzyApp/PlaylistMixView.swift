import SwiftUI

struct PlaylistMixView: View {
    @ObservedObject var store: PlaylistMixStore
    @ObservedObject var audio: AudioLibrary
    var onPlay: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""
    @State private var creating = false

    var body: some View {
        NavigationStack {
            List {
                if store.playlists.isEmpty {
                    ContentUnavailableView("No playlists", systemImage: "music.note.list",
                                           description: Text("Create a playlist to mix songs from your library."))
                }
                ForEach($store.playlists) { $playlist in
                    NavigationLink {
                        PlaylistEditor(playlist: $playlist, audio: audio, onPlay: onPlay)
                    } label: {
                        Label(playlist.name, systemImage: "music.note.list")
                    }
                }
                .onDelete { store.playlists.remove(atOffsets: $0) }
            }
            .glassListBackground()
            .navigationTitle("Playlist Mix")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        newName = ""
                        creating = true
                    } label: {
                        Label("New Playlist", systemImage: "plus")
                    }
                }
            }
            .alert("New Playlist", isPresented: $creating) {
                TextField("Playlist name", text: $newName)
                Button("Cancel", role: .cancel) {}
                Button("Create") {
                    let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !name.isEmpty { store.playlists.append(PlaylistMix(name: name)) }
                }
            }
        }
    }
}

private struct PlaylistEditor: View {
    @Binding var playlist: PlaylistMix
    @ObservedObject var audio: AudioLibrary
    var onPlay: () -> Void

    @State private var addSongs = false
    @State private var editing: TransitionSelection?

    private struct TransitionSelection: Identifiable {
        let pair: PlaylistMix.Pair
        let first: LocalSong
        let second: LocalSong
        var id: PlaylistMix.Pair { pair }
    }

    var body: some View {
        List {
            Section {
                Button {
                    audio.playMix(playlist)
                    onPlay()
                } label: {
                    Label("Play Mix", systemImage: "play.fill")
                }
                .disabled(!playlist.entries.contains { song(for: $0) != nil })

                Button {
                    addSongs = true
                } label: {
                    Label("Add Songs", systemImage: "plus")
                }
            }
            Section("Track order") {
                ForEach(playlist.entries) { entry in
                    Button(song(for: entry)?.title ?? "Unavailable song") {
                        audio.playMix(playlist, startingAt: entry.id)
                        onPlay()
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
        }
        .glassListBackground()
        .navigationTitle(playlist.name)
        .toolbar { EditButton() }
        .sheet(isPresented: $addSongs) {
            NavigationStack {
                List(audio.songs) { song in
                    Button {
                        playlist.entries.append(.init(songKey: song.libraryKey))
                    } label: {
                        HStack {
                            Text(song.title)
                            Spacer()
                            let count = playlist.entries.filter { $0.songKey == song.libraryKey }.count
                            if count > 0 { Text("\(count)").foregroundStyle(.secondary) }
                            Image(systemName: "plus.circle")
                        }
                    }
                }
                .glassListBackground()
                .navigationTitle("Add Songs")
                .toolbar { Button("Done") { addSongs = false } }
                .overlay {
                    if audio.songs.isEmpty {
                        ContentUnavailableView("No audio files", systemImage: "music.note",
                                               description: Text("Import songs in Library first."))
                    }
                }
            }
        }
        .sheet(item: $editing) { selection in
            TransitionEditor(first: selection.first, second: selection.second, audio: audio,
                             settings: Binding(
                                get: { playlist.transitions[selection.pair] ?? MixTransition() },
                                set: { playlist.transitions[selection.pair] = $0 }
                             ))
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
    @State private var firstAnalysis: MixAnalysis?
    @State private var secondAnalysis: MixAnalysis?
    @State private var previewID: UUID?

    var body: some View {
        NavigationStack {
            Form {
                Section("Waveforms") {
                    waveform(first, analysis: firstAnalysis, cue: outgoingMarker)
                    waveform(second, analysis: secondAnalysis, cue: incomingMarker)
                }
                Section("Transition") {
                    Toggle("Auto Crossfade", isOn: $settings.automatic)
                    if !settings.automatic {
                        Picker("Fade curve", selection: $settings.curve) {
                            ForEach(MixCurve.allCases) { curve in Text(curve.rawValue).tag(curve) }
                        }
                        if settings.curve != .cut {
                            secondsSlider("Overlap", value: $settings.duration, range: 0.5...20)
                            Picker("Effect", selection: Binding(
                                get: { settings.effect ?? .none },
                                set: { settings.effect = $0 }
                            )) {
                                ForEach(MixEffect.allCases) { effect in Text(effect.rawValue).tag(effect) }
                            }
                        }
                        secondsSlider("Skip end of first song", value: $settings.tail, range: 0...30)
                        secondsSlider("Start second song at", value: $settings.cue, range: 0...30)
                    }
                    Toggle("Match Tempo", isOn: $settings.matchTempo)
                    if settings.matchTempo {
                        Stepper("First song: \(Int(settings.outgoingBPM)) BPM", value: $settings.outgoingBPM,
                                in: 50...220)
                        Stepper("Second song: \(Int(settings.incomingBPM)) BPM", value: $settings.incomingBPM,
                                in: 50...220)
                        if let firstBPM = firstAnalysis?.bpm, let secondBPM = secondAnalysis?.bpm {
                            Button("Use Estimated BPMs") {
                                settings.outgoingBPM = firstBPM
                                settings.incomingBPM = secondBPM
                            }
                        }
                    }
                }
                Section {
                    Button {
                        let outgoing = PlaylistMix.Entry(songKey: first.libraryKey)
                        let incoming = PlaylistMix.Entry(songKey: second.libraryKey)
                        let preview = PlaylistMix(name: "Transition Preview", entries: [outgoing, incoming],
                                                  transitions: [.init(outgoing: outgoing.id, incoming: incoming.id): settings])
                        previewID = preview.id
                        audio.playMix(preview, preview: true)
                    } label: {
                        Label("Preview Transition", systemImage: "headphones")
                    }
                    if let previewID, audio.isPlayingMix(previewID), audio.isPlaying {
                        Button("Stop Preview", role: .cancel) { audio.endPreview(previewID) }
                    }
                }
            }
            .glassListBackground()
            .navigationTitle("Edit Transition")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
        .task {
            async let outgoing = analyze(first.url)
            async let incoming = analyze(second.url)
            (firstAnalysis, secondAnalysis) = await (outgoing, incoming)
        }
        .onDisappear {
            if let previewID { audio.endPreview(previewID) }
        }
    }

    private var outgoingMarker: Double? {
        guard let duration = firstAnalysis?.duration, duration > 0 else { return nil }
        let available = duration - min(settings.trimmedTail, max(duration - 0.25, 0))
        return (available - min(settings.overlap, available * 0.7)) / duration
    }

    private var incomingMarker: Double? {
        guard let duration = secondAnalysis?.duration, duration > 0 else { return nil }
        return min(settings.cuePoint, max(duration - 0.25, 0)) / duration
    }

    private func analyze(_ url: URL) async -> MixAnalysis? {
        let analysis = Task.detached(priority: .userInitiated) { try? MixAnalysis.read(url) }
        return await withTaskCancellationHandler {
            await analysis.value
        } onCancel: {
            analysis.cancel()
        }
    }

    private func secondsSlider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading) {
            HStack {
                Text(title)
                Spacer()
                Text(value.wrappedValue.formatted(.number.precision(.fractionLength(1))) + " s")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Slider(value: value, in: range, step: 0.5)
                .accessibilityLabel(title)
        }
    }

    private func waveform(_ song: LocalSong, analysis: MixAnalysis?, cue: Double?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(song.title).font(.subheadline.weight(.semibold))
            if let analysis, !analysis.waveform.isEmpty {
                Canvas { context, size in
                    let count = CGFloat(analysis.waveform.count)
                    let spacing = size.width / count
                    for (index, peak) in analysis.waveform.enumerated() {
                        let bar = CGFloat(peak) * size.height * 0.85 + 2
                        let rect = CGRect(x: CGFloat(index) * spacing, y: (size.height - bar) / 2,
                                          width: max(spacing - 1, 0.5), height: bar)
                        context.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(.secondary))
                    }
                    if let cue {
                        let x = min(max(CGFloat(cue) * size.width, 1), size.width - 1)
                        context.fill(Path(CGRect(x: x - 1, y: 0, width: 2, height: size.height)),
                                     with: .color(.accentColor))
                    }
                }
                .frame(height: 40)
                .accessibilityHidden(true)
                let estimates = [
                    analysis.bpm.map { "\(Int($0)) BPM" },
                    analysis.key
                ].compactMap { $0 }
                if !estimates.isEmpty {
                    Text("Estimated " + estimates.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("Waveform unavailable").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
