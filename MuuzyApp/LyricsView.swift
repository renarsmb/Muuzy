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
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ScaledMetric(relativeTo: .title) private var lyricSize = 33.0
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
        }
    }

    private func syncedSheet(_ lyrics: SongLyrics) -> some View {
        let lines = lyrics.lines.filter { !$0.text.isEmpty }
        let active = lyrics.activeLine(at: audio.time)?.id
        let activeIndex = lines.firstIndex { $0.id == active }
        return GeometryReader { geometry in
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                            lyricButton(line, isActive: line.id == active,
                                        distance: activeIndex.map { abs($0 - index) } ?? 0)
                                .id(line.id)
                        }
                    }
                    .padding(.horizontal, 12)
                }
                .contentMargins(.vertical, geometry.size.height * 0.48, for: .scrollContent)
                .scrollIndicators(.hidden)
                .onScrollPhaseChange { _, phase in
                    if phase == .interacting { following = false }
                }
                .onChange(of: active, initial: true) { previous, line in
                    if following { scroll(to: line, in: reader, animated: previous != nil && previous != line) }
                }
                .mask {
                    if reduceTransparency {
                        Rectangle()
                    } else {
                        LinearGradient(stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .black, location: 0.12),
                            .init(color: .black, location: 0.84),
                            .init(color: .clear, location: 1)
                        ], startPoint: .top, endPoint: .bottom)
                    }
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

    private func lyricButton(_ line: SongLyrics.Line, isActive: Bool, distance: Int) -> some View {
        let isFocused = isActive || !following
        let emphasis = isActive ? 1.0 : (following && distance > 1 ? 0.42 : 0.68)
        return Button {
            following = true
            audio.seek(to: line.start)
        } label: {
            beatText(line, isActive: isActive)
                .font(.system(size: lyricSize, weight: .bold, design: .rounded))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 6)
                .opacity(reduceTransparency ? max(emphasis, 0.72) : emphasis)
                .blur(radius: (isFocused || distance < 3 || reduceTransparency) ? 0 : 1)
                .scaleEffect(isActive || reduceMotion ? 1 : 0.97, anchor: .leading)
                .shadow(color: isActive ? tint.opacity(0.28) : .clear, radius: 11)
                .animation(reduceMotion ? nil : .smooth(duration: 0.36), value: emphasis)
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
        var text = AttributedString()
        for (index, word) in words.enumerated() {
            var part = AttributedString((index == 0 ? "" : " ") + String(word))
            if beats.indices.contains(index) {
                let progress = min(1, max(0, (audio.time - beats[index]) / 0.22))
                part.foregroundColor = Color.primary.opacity(0.45 + 0.55 * progress)
            }
            text += part
        }
        return Text(text)
    }

    private func scroll(to id: Int?, in reader: ScrollViewProxy, animated: Bool = true) {
        withAnimation(reduceMotion || !animated ? nil : .smooth(duration: 0.56, extraBounce: 0)) {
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
