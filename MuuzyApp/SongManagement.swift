import AVFoundation
import CryptoKit
import SwiftUI
import UniformTypeIdentifiers

enum LocalLyricFiles {
    private static func location(for song: LocalSong) -> URL {
        let key = SHA256.hash(data: Data(song.libraryKey.utf8)).map { String(format: "%02x", $0) }.joined()
        return URL.applicationSupportDirectory.appending(component: "EditedLyrics").appending(component: key + ".json")
    }

    static func load(for song: LocalSong) -> SongLyrics? {
        guard let data = try? Data(contentsOf: location(for: song)) else { return nil }
        return try? JSONDecoder().decode(SongLyrics.self, from: data)
    }

    static func save(_ lyrics: SongLyrics, for song: LocalSong) throws {
        let file = location(for: song)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(lyrics).write(to: file, options: .atomic)
    }

    static func remove(for song: LocalSong) {
        try? FileManager.default.removeItem(at: location(for: song))
    }
}

enum LyricTimestamp {
    static func parse(_ raw: String) -> Double? {
        let text = raw.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.init(charactersIn: "[]")))
        let clock = #/^(\d+)[:.]([0-5]\d)(?:[.:](\d{1,3}))?$/#
        if let match = text.wholeMatch(of: clock), let minutes = Double(match.1), let seconds = Double(match.2) {
            let time = minutes * 60 + seconds + (match.3.flatMap { Double("0.\($0)") } ?? 0)
            return time.isFinite ? time : nil
        }
        guard let time = Double(text), time.isFinite, time >= 0 else { return nil }
        return time
    }

    static func label(_ time: Double) -> String {
        let cents = Int((min(max(time.isFinite ? time : 0, 0), 999_999) * 100).rounded())
        return String(format: "%02d:%02d.%02d", cents / 6000, (cents / 100) % 60, cents % 100)
    }
}

struct ManageSongsView: View {
    @ObservedObject var audio: AudioLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var deleting: LocalSong?

    var body: some View {
        NavigationStack {
            List {
                ForEach(audio.songs.filter {
                    search.isEmpty || $0.title.localizedStandardContains(search) || $0.artist.localizedStandardContains(search)
                }) { song in
                    NavigationLink {
                        SongDetailView(audio: audio, song: song)
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(song.title)
                            Text(song.artist).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button("Delete", systemImage: "trash", role: .destructive) { deleting = song }
                    }
                }
            }
            .overlay {
                if audio.songs.isEmpty {
                    ContentUnavailableView("No saved songs", systemImage: "music.note",
                                           description: Text("Import or download a song to edit it here."))
                }
            }
            .glassListBackground()
            .searchable(text: $search)
            .navigationTitle("Manage Songs")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
            .confirmationDialog("Delete this song from iPhone?", isPresented: Binding(
                get: { deleting != nil }, set: { if !$0 { deleting = nil } }
            ), presenting: deleting) { song in
                Button("Delete \(song.title)", role: .destructive) { audio.deleteSong(song) }
            }
        }
    }
}

private struct SongDetailView: View {
    @ObservedObject var audio: AudioLibrary
    let song: LocalSong
    @State private var title = ""
    @State private var artist = ""
    @State private var album = ""
    @State private var loaded = false

    var body: some View {
        Form {
            Section {
                HStack {
                    Spacer()
                    SongArtwork(song: current, online: !audio.offlineMode) {
                        Image(systemName: "music.note").font(.largeTitle).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(.regularMaterial)
                    }
                    .frame(width: 128, height: 128)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    Spacer()
                }
                TextField("Title", text: $title)
                TextField("Artist", text: $artist)
                TextField("Album", text: $album)
                Button("Save Song Details") { audio.editSong(current, title: title, artist: artist, album: album) }
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Section {
                NavigationLink("Edit Lyrics & Timing") {
                    LyricsTimingEditor(audio: audio, song: current)
                }
            }
        }
        .glassListBackground()
        .navigationTitle("Song Details")
        .task {
            guard !loaded else { return }
            let identity = await TrackIdentity.read(current)
            guard !Task.isCancelled else { return }
            title = identity.title
            artist = identity.artist ?? ""
            album = identity.album ?? ""
            loaded = true
        }
    }

    private var current: LocalSong { audio.songs.first { $0.id == song.id } ?? song }
}

struct LyricsTimingEditor: View {
    struct Row: Identifiable {
        let id = UUID()
        var text = ""
        var start = ""
        var end = ""
        var beats: [Double] = []

        init(text: String = "") { self.text = text }

        init(_ line: SongLyrics.Line) {
            text = line.text
            start = LyricTimestamp.label(line.start)
            end = line.end.map(LyricTimestamp.label) ?? ""
            beats = line.beats ?? []
        }
    }

    @ObservedObject var audio: AudioLibrary
    let song: LocalSong
    @State private var rows: [Row] = []
    @State private var current: Row.ID?
    @State private var loaded = false
    @State private var changed = false
    @State private var importing = false
    @State private var message: String?
    @FocusState private var editingText: Bool

    private var isCurrentSong: Bool { audio.selected?.id == song.id }

    var body: some View {
        ScrollViewReader { reader in
            List {
                Section {
                    HStack {
                        Button(isCurrentSong && audio.isPlaying ? "Pause" : "Play",
                               systemImage: isCurrentSong && audio.isPlaying ? "pause.fill" : "play.fill") {
                            editingText = false
                            if isCurrentSong { audio.togglePlayback() }
                            else { audio.play(song) }
                        }
                        .buttonStyle(.borderless)
                        Spacer()
                        Text(LyricTimestamp.label(isCurrentSong ? audio.time : 0))
                            .font(.body.monospacedDigit())
                    }
                    Button("Import LRC", systemImage: "doc.badge.plus") { importing = true }
                    if !loaded { ProgressView("Loading lyrics") }
                }

                ForEach($rows) { $row in
                    VStack(alignment: .leading, spacing: 9) {
                        Button {
                            current = row.id
                            if isCurrentSong, let time = LyricTimestamp.parse(row.start) { audio.seek(to: time) }
                        } label: {
                            Text(current == row.id ? "Selected line" : "Select line")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.borderless)
                        TextField("Lyric line", text: $row.text, axis: .vertical)
                            .focused($editingText)
                        HStack(spacing: 12) {
                            timestampField("Start", text: $row.start)
                            timestampField("End", text: $row.end)
                        }
                        if !row.beats.isEmpty {
                            Button("Clear \(row.beats.count) beat marks", role: .destructive) { row.beats = [] }
                                .buttonStyle(.borderless)
                                .font(.caption)
                        }
                    }
                    .onChange(of: row.text) { _, _ in changed = true }
                    .onChange(of: row.start) { _, _ in changed = true }
                    .onChange(of: row.end) { _, _ in changed = true }
                    .listRowBackground(current == row.id ? Color.accentColor.opacity(0.13) : Color.clear)
                    .id(row.id)
                }
                .onDelete { offsets in
                    rows.remove(atOffsets: offsets)
                    if !rows.contains(where: { $0.id == current }) { current = rows.first?.id }
                    changed = true
                }

                Button("Add Line", systemImage: "plus") {
                    let row = Row()
                    rows.append(row)
                    current = row.id
                    changed = true
                }
            }
            .glassListBackground()
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: current) { _, id in
                if let id { withAnimation { reader.scrollTo(id, anchor: .center) } }
            }
        }
        .safeAreaInset(edge: .bottom) {
            ViewThatFits {
                HStack(spacing: 9) { timingButtons }
                VStack(spacing: 7) { timingButtons }
            }
            .padding(9)
            .playerGlass(cornerRadius: 24)
            .padding(.horizontal, 10)
            .padding(.bottom, 5)
        }
        .navigationTitle("Lyric Timing")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Save") { save() }.disabled(!changed)
        }
        .task {
            let duration: Double
            if isCurrentSong { duration = audio.duration }
            else if song.url.isFileURL, let file = try? AVAudioFile(forReading: song.url) {
                duration = Double(file.length) / file.processingFormat.sampleRate
            } else { duration = 0 }
            let lyrics = try? await LyricsClient().lyrics(for: song,
                duration: duration, allowNetwork: !audio.offlineMode)
            guard !Task.isCancelled else { return }
            if !changed {
                if let lyrics { apply(lyrics) }
                if rows.isEmpty { rows = [Row()]; current = rows.first?.id }
            }
            loaded = true
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [
            UTType(filenameExtension: "lrc") ?? .plainText, .plainText
        ]) { result in
            do {
                let url = try result.get()
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                let data = try Data(contentsOf: url)
                guard data.count < 2_000_000,
                      let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) else {
                    throw CocoaError(.fileReadInapplicableStringEncoding)
                }
                let lines = SongLyrics.parse(text)
                guard lines.contains(where: { !$0.text.isEmpty }) else {
                    message = "This LRC file has no timed lyrics."
                    return
                }
                apply(SongLyrics(lines: lines, plainText: nil))
                changed = true
            } catch { message = error.localizedDescription }
        }
        .alert("Lyrics", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") { message = nil }
        } message: { Text(message ?? "") }
    }

    private var index: Int? { rows.firstIndex { $0.id == current } }

    @ViewBuilder
    private var timingButtons: some View {
        Button("Start", systemImage: "clock") {
            guard let index else { return }
            rows[index].start = LyricTimestamp.label(timestamp())
            changed = true
        }
        .buttonStyle(PlayerGlassButtonStyle())
        .disabled(!isCurrentSong || index == nil)

        Button("Beat", systemImage: "waveform") {
            guard let index else { return }
            let time = timestamp()
            if rows[index].start.isEmpty { rows[index].start = LyricTimestamp.label(time) }
            rows[index].beats.append(time)
            changed = true
        }
        .buttonStyle(PlayerGlassButtonStyle())
        .disabled(!isCurrentSong || index == nil)

        Button("End & Next", systemImage: "arrow.down") {
            guard let index else { return }
            let time = timestamp()
            rows[index].end = LyricTimestamp.label(time)
            if rows.indices.contains(index + 1) {
                if rows[index + 1].start.isEmpty { rows[index + 1].start = LyricTimestamp.label(time) }
                current = rows[index + 1].id
            }
            changed = true
        }
        .buttonStyle(PlayerGlassButtonStyle())
        .disabled(!isCurrentSong || index == nil)
    }

    private func timestampField(_ prompt: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(prompt).font(.caption).foregroundStyle(.secondary)
            TextField("01:22.01", text: text)
                .font(.body.monospacedDigit())
                .keyboardType(.numbersAndPunctuation)
                .focused($editingText)
                .accessibilityLabel(prompt)
        }
    }

    private func timestamp() -> Double {
        audio.refresh()
        return audio.time
    }

    private func apply(_ lyrics: SongLyrics) {
        rows = lyrics.lines.isEmpty
            ? (lyrics.plainText ?? "").split(whereSeparator: \.isNewline).map { Row(text: String($0)) }
            : lyrics.lines.map(Row.init)
        current = rows.first?.id
    }

    private func save() {
        let content = rows.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !$0.start.isEmpty }
        let plain = content.map(\.text).joined(separator: "\n")
        var lines: [SongLyrics.Line] = []
        for (index, row) in content.enumerated() {
            let start = LyricTimestamp.parse(row.start)
            let end = LyricTimestamp.parse(row.end)
            if (!row.start.isEmpty && start == nil) || (!row.end.isEmpty && end == nil)
                || (end != nil && start == nil) || (start ?? 0) > (end ?? .infinity) {
                message = "Check the timestamps on line \(index + 1). Use a format like 01:22.01 or 01.22:01."
                return
            }
            if let start {
                lines.append(.init(id: index, start: start, text: row.text, end: end,
                                   beats: row.beats.filter { $0 >= start && $0 < (end ?? .infinity) }.sorted()))
            }
        }
        if !lines.isEmpty, lines.count != content.count {
            message = "Give each line a start time before saving timed lyrics."
            return
        }
        do {
            try audio.saveLyrics(SongLyrics(lines: lines.sorted {
                ($0.start, $0.id) < ($1.start, $1.id)
            }, plainText: plain.isEmpty ? nil : plain), for: song)
            changed = false
        } catch { message = error.localizedDescription }
    }
}
