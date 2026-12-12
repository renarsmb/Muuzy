import Combine
import SwiftUI

@MainActor
final class PlayerLyrics: ObservableObject {
    enum Phase {
        case loading, available(SongLyrics), unavailable, failed
    }

    struct Lookup: Hashable {
        let songID: LocalSong.ID?
        let hasDuration: Bool
        let allowNetwork: Bool
        let attempt: Int
        let revision: Int
    }

    @Published private var phase: Phase = .loading
    @Published private(set) var attempt = 0
    private var lookup: Lookup?

    func phase(for song: LocalSong) -> Phase {
        lookup?.songID == song.id ? phase : .loading
    }

    func retry() { attempt += 1 }

    func load(_ key: Lookup, song: LocalSong?, duration: TimeInterval) async {
        guard lookup != key, let song, song.id == key.songID else { return }
        lookup = key
        phase = .loading
        do {
            let lyrics = try await LyricsClient().lyrics(for: song, duration: duration, allowNetwork: key.allowNetwork)
            try Task.checkCancellation()
            guard lookup == key else { return }
            phase = lyrics.map { .available($0) } ?? .unavailable
        } catch {
            guard lookup == key else { return }
            if Task.isCancelled { lookup = nil }
            else { phase = .failed }
        }
    }
}

struct LyricsView: View {
    @ObservedObject var audio: AudioLibrary
    @ObservedObject var lyrics: PlayerLyrics
    let song: LocalSong
    let tint: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var following = true

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(song.title)
                    .font(.system(.title3, design: .rounded, weight: .bold))
                    .lineLimit(1)
                Text(song.artist)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 4)

            switch lyrics.phase(for: song) {
            case .loading:
                ProgressView("Finding lyrics…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .unavailable:
                ContentUnavailableView(
                    "No lyrics found", systemImage: "quote.bubble",
                    description: Text(audio.offlineMode ? "Lyrics aren’t saved on this iPhone for this song."
                                      : "Import an LRC file or edit lyrics in Settings.")
                )
            case .failed:
                ContentUnavailableView {
                    Label("Couldn’t load lyrics", systemImage: "wifi.exclamationmark")
                } description: {
                    Text("Check your connection and try again.")
                } actions: {
                    Button("Retry") { lyrics.retry() }
                        .buttonStyle(.bordered)
                }
            case .available(let lyrics):
                lyricSheet(lyrics)
                if LocalLyricFiles.load(for: song) == nil {
                    Link("Lyrics from LRCLIB", destination: LyricsClient.source)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                }
            }
        }
    }

    @ViewBuilder
    private func lyricSheet(_ lyrics: SongLyrics) -> some View {
        if lyrics.lines.isEmpty {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Unsynced lyrics")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(verbatim: lyrics.plainText ?? "")
                        .font(.system(.title3, design: .rounded, weight: .semibold))
                        .lineSpacing(6)
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .playerGlass(cornerRadius: 28)
        } else {
            syncedSheet(lyrics)
                .playerGlass(cornerRadius: 28)
        }
    }

    private func syncedSheet(_ lyrics: SongLyrics) -> some View {
        let active = lyrics.activeLine(at: audio.time)?.id
        return GeometryReader { geometry in
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(lyrics.lines) { line in
                            if !line.text.isEmpty {
                                lyricButton(line, isActive: line.id == active)
                                    .id(line.id)
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.top, 12)
                    .padding(.bottom, geometry.size.height * 0.55)
                }
                .simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { _ in
                    if following { following = false }
                })
                .onChange(of: active, initial: true) { _, line in
                    if following { scroll(to: line, in: reader) }
                }
                .overlay(alignment: .bottomTrailing) {
                    if !following {
                        Button {
                            following = true
                            scroll(to: active, in: reader)
                        } label: {
                            Label("Follow playback", systemImage: "location.fill")
                                .font(.footnote.weight(.semibold))
                                .padding(.horizontal, 13)
                                .frame(minHeight: 44)
                                .playerGlass(cornerRadius: 22, interactive: true)
                        }
                        .buttonStyle(.plain)
                        .padding(10)
                    }
                }
            }
        }
    }

    private func lyricButton(_ line: SongLyrics.Line, isActive: Bool) -> some View {
        Button {
            following = true
            audio.seek(to: line.start)
        } label: {
            beatText(line, isActive: isActive)
                .font(.system(.title, design: .rounded, weight: .heavy))
                .foregroundStyle(isActive ? Color.primary : Color.secondary)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(isActive ? tint : Color.clear, in: RoundedRectangle(cornerRadius: 18))
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: isActive)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isActive ? [.isSelected] : [])
        .accessibilityHint("Seeks to this lyric")
    }

    private func beatText(_ line: SongLyrics.Line, isActive: Bool) -> Text {
        let beats = line.beats ?? []
        guard isActive, !beats.isEmpty else { return Text(verbatim: line.text) }
        let words = line.text.split(whereSeparator: \.isWhitespace)
        let elapsed = beats.filter { $0 <= audio.time }.count
        var text = AttributedString()
        for (index, word) in words.enumerated() {
            var part = AttributedString((index == 0 ? "" : " ") + String(word))
            part.foregroundColor = index < elapsed ? Color.primary : Color.secondary
            text += part
        }
        return Text(text)
    }

    private func scroll(to id: Int?, in reader: ScrollViewProxy) {
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.4)) {
            if let id { reader.scrollTo(id, anchor: .center) }
        }
    }
}

struct PlayerLyricPreview: View {
    let phase: PlayerLyrics.Phase
    let time: Double
    let tint: Color
    let open: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Label("Lyrics", systemImage: "quote.bubble")
                        .font(.caption.weight(.semibold))
                    Spacer()
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.caption2.weight(.semibold))
                        .accessibilityHidden(true)
                }
                .foregroundStyle(.secondary)

                switch phase {
                case .loading:
                    ProgressView("Finding lyrics…").font(.footnote)
                case .unavailable:
                    Text("No lyrics found").font(.subheadline)
                case .failed:
                    Text("Couldn’t load lyrics").font(.subheadline)
                case .available(let lyrics):
                    previewLines(lyrics)
                }
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .playerGlass(cornerRadius: 23, interactive: true, tint: tint)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens full lyrics")
    }

    @ViewBuilder
    private func previewLines(_ lyrics: SongLyrics) -> some View {
        if lyrics.lines.isEmpty {
            Text(verbatim: lyrics.plainText ?? "")
                .font(.headline.weight(.bold))
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .lineLimit(3)
        } else {
            let active = lyrics.activeLine(at: time)?.id
            let lines = lyrics.lines.filter { !$0.text.isEmpty }
            let start = lines.firstIndex { $0.id == active }
                ?? lines.firstIndex { $0.start > time } ?? lines.startIndex
            VStack(spacing: 4) {
                ForEach(lines.dropFirst(start).prefix(2)) { line in
                    let highlighted = line.id == active
                    Text(verbatim: line.text)
                        .font(highlighted ? .title3.weight(.heavy) : .headline.weight(.medium))
                        .foregroundStyle(highlighted ? Color.primary : Color.secondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(highlighted ? 2 : 1)
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: active ?? -start - 1)
        }
    }
}
