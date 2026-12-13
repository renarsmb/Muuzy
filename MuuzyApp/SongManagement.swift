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
        var wordTimes: [String] = []

        init(text: String = "") {
            self.text = text
            wordTimes = Array(repeating: "", count: words.count)
        }

        init(_ line: SongLyrics.Line) {
            text = line.text
            start = LyricTimestamp.label(line.start)
            end = line.end.map(LyricTimestamp.label) ?? ""
            wordTimes = line.wordTimings.map { $0.map(LyricTimestamp.label) ?? "" }
        }

        var words: [String] { SongLyrics.words(in: text) }

        mutating func realignWords(from previousText: String) {
            let oldWords = SongLyrics.words(in: previousText)
            let newWords = words
            guard oldWords != newWords else { return }
            if oldWords.count != wordTimes.count {
                wordTimes = Array(repeating: "", count: newWords.count)
                return
            }
            for change in newWords.difference(from: oldWords) {
                switch change {
                case .remove(let offset, _, _): wordTimes.remove(at: offset)
                case .insert(let offset, _, _): wordTimes.insert("", at: offset)
                }
            }
        }
    }

    @ObservedObject var audio: AudioLibrary
    let song: LocalSong
    @State private var rows: [Row] = []
    @State private var current: Row.ID?
    @State private var loaded = false
    @State private var changed = false
    @State private var importing = false
    @State private var wordEditorLine: Row.ID?
    @State private var startAtFirstWord = false
    @State private var enteringText = false
    @State private var pastedText = ""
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
                        LyricPlayheadLabel(playhead: audio.playhead, isCurrentSong: isCurrentSong)
                    }
                    Button("Import Lyrics File", systemImage: "doc.badge.plus") { importing = true }
                    Button("Paste or Type Lyrics", systemImage: "text.alignleft") {
                        pastedText = rows.map(\.text).joined(separator: "\n")
                        enteringText = true
                    }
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
                        Button("Word Timing", systemImage: "waveform") {
                            editingText = false
                            current = row.id
                            startAtFirstWord = false
                            wordEditorLine = row.id
                        }
                        .buttonStyle(.borderless)
                        .disabled(row.words.isEmpty)
                    }
                    .onChange(of: row.text) { previous, _ in
                        row.realignWords(from: previous)
                        changed = true
                    }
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
                if lines.contains(where: { !$0.text.isEmpty }) {
                    apply(SongLyrics(lines: lines, plainText: nil))
                    changed = true
                } else {
                    applyPlainText(text)
                }
            } catch { message = error.localizedDescription }
        }
        .sheet(isPresented: Binding(
            get: { wordEditorLine != nil },
            set: { if !$0 { wordEditorLine = nil } }
        )) {
            if let id = wordEditorLine, let original = rows.first(where: { $0.id == id }) {
                LyricWordTimingView(audio: audio, playhead: audio.playhead, song: song, row: Binding(
                    get: { rows.first(where: { $0.id == id }) ?? original },
                    set: { updated in
                        guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
                        rows[index] = updated
                        changed = true
                    }
                ), startAtFirstWord: startAtFirstWord, nextLine: {
                    guard let position = rows.firstIndex(where: { $0.id == id }),
                          let next = rows.dropFirst(position + 1).first(where: { !$0.words.isEmpty }) else { return false }
                    current = next.id
                    startAtFirstWord = true
                    wordEditorLine = next.id
                    return true
                })
                .id(id)
            }
        }
        .sheet(isPresented: $enteringText) {
            NavigationStack {
                TextEditor(text: $pastedText)
                    .padding(12)
                    .accessibilityLabel("Lyrics text")
                    .navigationTitle("Lyrics Text")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel") { enteringText = false }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Apply") {
                                applyPlainText(pastedText)
                                enteringText = false
                            }
                            .disabled(pastedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
            }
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

        Button("Words", systemImage: "waveform") {
            editingText = false
            startAtFirstWord = false
            wordEditorLine = current
        }
        .buttonStyle(PlayerGlassButtonStyle())
        .disabled(index.map { rows[$0].words.isEmpty } != false)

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
        audio.lyricPlaybackTime
    }

    private func apply(_ lyrics: SongLyrics) {
        rows = lyrics.lines.isEmpty
            ? (lyrics.plainText ?? "").split(whereSeparator: \.isNewline).map { Row(text: String($0)) }
            : lyrics.lines.map(Row.init)
        current = rows.first?.id
    }

    private func applyPlainText(_ text: String) {
        let lines = text.split(whereSeparator: \.isNewline).map(String.init)
        guard !lines.isEmpty else { return }
        let previousLines = rows.map(\.text)
        for change in lines.difference(from: previousLines) {
            switch change {
            case .remove(let offset, _, _): rows.remove(at: offset)
            case .insert(let offset, let line, _): rows.insert(Row(text: line), at: offset)
            }
        }
        if !rows.contains(where: { $0.id == current }) { current = rows.first?.id }
        changed = true
    }

    private func save() {
        let content = rows.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !$0.start.isEmpty }
        let plain = content.map(\.text).joined(separator: "\n")
        var lines: [SongLyrics.Line] = []
        for (index, row) in content.enumerated() {
            let words = row.wordTimes.map(LyricTimestamp.parse)
            let marked = words.compactMap { $0 }
            let start = row.start.isEmpty ? marked.min() : LyricTimestamp.parse(row.start)
            let end = LyricTimestamp.parse(row.end)
            if (!row.start.isEmpty && start == nil) || (!row.end.isEmpty && end == nil)
                || (end != nil && start == nil) || (start ?? 0) > (end ?? .infinity) {
                message = "Check the timestamps on line \(index + 1). Use a format like 01:22.01 or 01.22:01."
                return
            }
            let invalidWord = zip(row.wordTimes, words).contains { pair in
                !pair.0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && pair.1 == nil
            }
            let outOfOrder = zip(marked, marked.dropFirst()).contains { $0.0 > $0.1 }
            let outsideLine = marked.contains { $0 < (start ?? .infinity) || $0 >= (end ?? .infinity) }
            if invalidWord || outOfOrder || outsideLine {
                message = "Check word timing on line \(index + 1). Word starts must be in order and within the line."
                return
            }
            if let start {
                lines.append(.init(id: index, start: start, text: row.text, end: end,
                                   wordStarts: marked.isEmpty ? nil : words))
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

private struct LyricPlayheadLabel: View {
    @ObservedObject var playhead: PlaybackPlayhead
    let isCurrentSong: Bool

    var body: some View {
        Text(LyricTimestamp.label(isCurrentSong ? playhead.time : 0))
            .font(.body.monospacedDigit())
    }
}

private struct LyricWordTimingView: View {
    @ObservedObject var audio: AudioLibrary
    @ObservedObject var playhead: PlaybackPlayhead
    let song: LocalSong
    @Binding var row: LyricsTimingEditor.Row
    let startAtFirstWord: Bool
    let nextLine: () -> Bool

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var timestampFocus: Int?
    @State private var selectedWord: Int?
    @State private var recordingFinished = false

    private var isCurrentSong: Bool { audio.selected?.id == song.id }
    private var playing: Bool { isCurrentSong && audio.isPlaying }
    private var wordStarts: [TimeInterval?] { row.wordTimes.map(LyricTimestamp.parse) }

    var body: some View {
        NavigationStack {
            ScrollViewReader { reader in
                List {
                    Section {
                        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !playing || audio.buffering)) { _ in
                            let time = playing ? audio.lyricPlaybackTime : playhead.time
                            VStack(alignment: .leading, spacing: 12) {
                                KaraokeLyricText(text: row.text, wordStarts: wordStarts,
                                                 time: isCurrentSong ? time : -1,
                                                 tint: .cyan)
                                    .font(.title2.weight(.bold))
                                Text(LyricTimestamp.label(isCurrentSong ? time : 0))
                                    .font(.subheadline.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        HStack(spacing: 10) {
                            Button(playing ? "Pause" : "Play", systemImage: playing ? "pause.fill" : "play.fill") {
                                timestampFocus = nil
                                if isCurrentSong { audio.togglePlayback() } else { audio.play(song) }
                            }
                            Button("Replay Line", systemImage: "gobackward") {
                                if let start = lineStart {
                                    timestampFocus = nil
                                    audio.seek(to: start)
                                    if !audio.isPlaying { audio.togglePlayback() }
                                }
                            }
                            .disabled(!isCurrentSong || lineStart == nil || audio.duration <= 0)
                        }
                        .buttonStyle(PlayerGlassButtonStyle())
                    }

                    Section {
                        ForEach(row.words.indices, id: \.self) { index in
                            wordRow(index)
                                .id(index)
                        }
                    } header: {
                        Text("Word Starts")
                    } footer: {
                        Text("Play the song and tap Mark Word as each word begins. You can also enter or adjust a time.")
                    }
                }
                .glassListBackground()
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: selectedWord) { _, selected in
                    if let selected {
                        withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) {
                            reader.scrollTo(selected, anchor: .center)
                        }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 7) {
                    if let index = selectedWord, row.words.indices.contains(index) {
                        Text(row.words[index])
                            .font(.headline)
                            .lineLimit(1)
                    }
                    HStack {
                        Button("Mark Word", systemImage: "waveform") { markWord() }
                            .buttonStyle(PlayerGlassButtonStyle(tint: .cyan.opacity(0.23)))
                            .disabled(!playing || audio.buffering || selectedWord == nil)
                        Button("Next", systemImage: "arrow.right") { advanceWord() }
                            .buttonStyle(PlayerGlassButtonStyle())
                            .disabled(selectedWord == nil)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(9)
                .playerGlass(cornerRadius: 22)
                .padding(.horizontal, 12)
                .padding(.bottom, 5)
            }
            .navigationTitle("Word Timing")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .onAppear {
                guard selectedWord == nil, !recordingFinished else { return }
                selectedWord = startAtFirstWord ? row.words.indices.first
                    : row.wordTimes.firstIndex(of: "") ?? row.words.indices.first
            }
        }
    }

    private var lineStart: TimeInterval? {
        LyricTimestamp.parse(row.start) ?? wordStarts.compactMap { $0 }.min()
    }

    private func wordRow(_ index: Int) -> some View {
        let word = row.words[index]
        let time = wordStarts[index]
        return HStack(spacing: 10) {
            Button {
                selectedWord = index
                recordingFinished = false
                timestampFocus = nil
            } label: {
                Label(word, systemImage: selectedWord == index ? "circle.inset.filled" : "circle")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.borderless)
            .accessibilityAddTraits(selectedWord == index ? .isSelected : [])

            TextField("00:00.00", text: Binding(
                get: { row.wordTimes[index] },
                set: { setTime($0, at: index) }
            ))
            .font(.subheadline.monospacedDigit())
            .keyboardType(.numbersAndPunctuation)
            .multilineTextAlignment(.trailing)
            .frame(width: 92)
            .focused($timestampFocus, equals: index)
            .accessibilityLabel("Start time for \(word)")

            Menu {
                Button("Seek to Word", systemImage: "play") {
                    if let time { audio.seek(to: time) }
                }
                .disabled(time == nil || !isCurrentSong || audio.duration <= 0)
                Button("50 ms Earlier", systemImage: "minus") {
                    if let time { setTime(LyricTimestamp.label(time - 0.05), at: index) }
                }
                .disabled(time == nil)
                Button("50 ms Later", systemImage: "plus") {
                    if let time { setTime(LyricTimestamp.label(time + 0.05), at: index) }
                }
                .disabled(time == nil)
                Button("Clear Start Time", systemImage: "xmark", role: .destructive) {
                    row.wordTimes[index] = ""
                }
                .disabled(row.wordTimes[index].isEmpty)
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.body)
                    .frame(minWidth: 32, minHeight: 34)
            }
            .accessibilityLabel("Timing options for \(word)")
        }
        .listRowBackground(selectedWord == index ? Color.accentColor.opacity(0.14) : Color.clear)
    }

    private func markWord() {
        guard let index = selectedWord, row.wordTimes.indices.contains(index),
              playing, !audio.buffering else { return }
        timestampFocus = nil
        setTime(LyricTimestamp.label(audio.lyricPlaybackTime), at: index)
        advanceWord()
    }

    private func advanceWord() {
        guard let index = selectedWord else { return }
        timestampFocus = nil
        let next = index + 1
        if row.wordTimes.indices.contains(next) {
            selectedWord = next
        } else if !nextLine() {
            selectedWord = nil
            recordingFinished = true
        }
    }

    private func setTime(_ raw: String, at index: Int) {
        row.wordTimes[index] = raw
    }
}
