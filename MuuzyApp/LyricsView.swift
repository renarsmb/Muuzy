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
    private var completedLookup: Lookup?
    private var requestID: UUID?

    func phase(for song: LocalSong) -> Phase {
        lookup?.songID == song.id ? phase : .loading
    }

    func retry() { attempt += 1 }

    func load(_ key: Lookup, song: LocalSong?, duration: TimeInterval) async {
        guard completedLookup != key, let song, song.id == key.songID else { return }
        let request = UUID()
        requestID = request
        completedLookup = nil
        lookup = key
        phase = .loading
        do {
            let lyrics = try await LyricsClient().lyrics(for: song, duration: duration, allowNetwork: key.allowNetwork)
            try Task.checkCancellation()
            guard requestID == request else { return }
            completedLookup = key
            phase = lyrics.map { .available($0) } ?? .unavailable
        } catch {
            guard requestID == request else { return }
            if Task.isCancelled { lookup = nil }
            else { phase = .failed }
        }
    }
}

struct LyricsView: View {
    @ObservedObject var audio: AudioLibrary
    @ObservedObject var playhead: PlaybackPlayhead
    @ObservedObject var lyrics: PlayerLyrics
    let song: LocalSong
    let tint: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ScaledMetric(relativeTo: .title) private var lyricSize = 33.0
    @State private var following = true
    @State private var showingUntimedNotice = false

    var body: some View {
        let phase = lyrics.phase(for: song)
        let untimed: Bool = if case .available(let text) = phase {
            text.lines.isEmpty && text.plainText?.isEmpty == false
        } else {
            false
        }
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

            switch phase {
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
                    let provider = lyrics.provider ?? .lrclib
                    Link("Lyrics from \(provider.title)", destination: provider.website)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                }
            }
        }
        .overlay(alignment: .bottom) {
            if showingUntimedNotice {
                Label("No timed lyrics for this song", systemImage: "exclamationmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, 15)
                    .padding(.vertical, 11)
                    .playerGlass(cornerRadius: 18, tint: .orange.opacity(0.20))
                    .padding(.horizontal, 10)
                    .padding(.bottom, 8)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
        .task(id: untimed) {
            let animation: Animation? = reduceMotion ? nil : .easeInOut(duration: 0.18)
            withAnimation(animation) { showingUntimedNotice = untimed }
            guard untimed else { return }
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            withAnimation(animation) { showingUntimedNotice = false }
        }
    }

    @ViewBuilder
    private func lyricSheet(_ lyrics: SongLyrics) -> some View {
        if lyrics.lines.isEmpty {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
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
        let wordTimed = lines.contains { $0.wordTimings.contains { $0 != nil } }
        return TimelineView(.animation(minimumInterval: 1.0 / 30,
                                       paused: !wordTimed || !audio.isPlaying || audio.buffering)) { _ in
            let time = wordTimed ? audio.lyricPlaybackTime : playhead.time
            scrollingLyrics(lines, active: lyrics.activeLine(at: time)?.id, time: time)
        }
    }

    private func scrollingLyrics(_ lines: [SongLyrics.Line], active: Int?, time: TimeInterval) -> some View {
        let activeIndex = lines.firstIndex { $0.id == active }
        return GeometryReader { geometry in
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                            lyricButton(line, isActive: line.id == active, time: time,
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

    private func lyricButton(_ line: SongLyrics.Line, isActive: Bool, time: TimeInterval, distance: Int) -> some View {
        let isFocused = isActive || !following
        let emphasis = isActive ? 1.0 : (following && distance > 1 ? 0.42 : 0.68)
        return Button {
            following = true
            audio.seek(to: line.start)
        } label: {
            Group {
                if isActive {
                    KaraokeLyricText(text: line.text, wordStarts: line.wordTimings, time: time, tint: tint)
                } else {
                    Text(verbatim: line.text)
                }
            }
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

    private func scroll(to id: Int?, in reader: ScrollViewProxy, animated: Bool = true) {
        withAnimation(reduceMotion || !animated ? nil : .smooth(duration: 0.56, extraBounce: 0)) {
            if let id { reader.scrollTo(id, anchor: .center) }
        }
    }
}

struct KaraokeLyricText: View {
    let text: String
    let wordStarts: [TimeInterval?]
    let time: TimeInterval
    let tint: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if wordStarts.contains(where: { $0 != nil }) {
            markedText.textRenderer(KaraokeWordRenderer(starts: wordStarts, time: time, tint: tint,
                                                       reduceMotion: reduceMotion))
        } else {
            Text(verbatim: text)
        }
    }

    private var markedText: Text {
        var result = Text(verbatim: "")
        var cursor = text.startIndex
        for (index, word) in text.matches(of: #/\S+/#).enumerated() {
            result = result + Text(verbatim: String(text[cursor..<word.range.lowerBound]))
            result = result + Text(verbatim: String(word.output)).customAttribute(KaraokeWord(index: index))
            cursor = word.range.upperBound
        }
        return result + Text(verbatim: String(text[cursor...]))
    }
}

private struct KaraokeWord: TextAttribute {
    let index: Int
}

private struct KaraokeWordRenderer: TextRenderer {
    let starts: [TimeInterval?]
    let time: TimeInterval
    let tint: Color
    let reduceMotion: Bool

    var displayPadding: EdgeInsets { EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8) }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        let active = starts.lastIndex { $0.map { $0 <= time } ?? false }
        for line in layout {
            for run in line {
                guard let word = run[KaraokeWord.self], starts.indices.contains(word.index) else {
                    context.draw(run)
                    continue
                }
                var ink = context
                if let start = starts[word.index] {
                    if word.index == active {
                        let emphasis = reduceMotion ? 1 : min(1, max(0, (time - start) / 0.11))
                        ink.opacity = 0.62 + 0.38 * emphasis
                        ink.addFilter(.shadow(color: tint.opacity(0.38 + 0.42 * emphasis), radius: 5))
                    } else if time < start {
                        ink.opacity = 0.46
                    }
                } else {
                    ink.opacity = 0.70
                }
                ink.draw(run)
            }
        }
    }
}

struct PlayerLyricPreview: View {
    @ObservedObject var audio: AudioLibrary
    @ObservedObject var playhead: PlaybackPlayhead
    let phase: PlayerLyrics.Phase
    let tint: Color
    let open: () -> Void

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
                    MiniLyricSlots(lines: .init(primary: "Finding lyrics…"))
                case .unavailable:
                    MiniLyricSlots(lines: .init(primary: "No lyrics found"))
                case .failed:
                    MiniLyricSlots(lines: .init(primary: "Couldn’t load lyrics"))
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
            MiniLyricSlots(lines: .init(primary: lyrics.plainText ?? ""))
        } else {
            let lines = lyrics.lines.filter { !$0.text.isEmpty }
            let wordTimed = lines.contains {
                $0.wordStarts?.contains { $0 != nil } == true || $0.beats?.isEmpty == false
            }
            TimelineView(.animation(minimumInterval: 1.0 / 30,
                                   paused: !wordTimed || !audio.isPlaying || audio.buffering)) { _ in
                let time = wordTimed ? audio.lyricPlaybackTime : playhead.time
                let active = lyrics.activeLine(at: time)?.id
                let start = lines.firstIndex { $0.id == active }
                    ?? lines.firstIndex { $0.start > time } ?? lines.startIndex
                let excerpt = lines.dropFirst(start).prefix(2)
                let main = excerpt.first
                MiniLyricAnimation(lines: .init(primary: main?.text ?? "", next: excerpt.dropFirst().first?.text ?? "",
                                                lineID: main?.id, wordStarts: main?.wordTimings ?? []), time: time)
            }
        }
    }
}

private struct MiniLyricLines: Equatable {
    let primary: String
    var next = ""
    var lineID: Int? = nil
    var wordStarts: [TimeInterval?] = []
}

private struct MiniLyricAnimation: View {
    let lines: MiniLyricLines
    let time: TimeInterval
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var displayed: MiniLyricLines?
    @State private var previous: MiniLyricLines?
    @State private var position = 0.0
    @State private var start = -1.0

    var body: some View {
        MiniLyricSlide(previous: previous, current: displayed ?? lines, time: time, position: position, start: start)
            .onChange(of: lines, initial: true) { _, incoming in
                guard let displayed, !reduceMotion else {
                    self.displayed = incoming
                    previous = nil
                    return
                }
                withAnimation(.smooth(duration: 0.37, extraBounce: 0)) {
                    previous = displayed
                    self.displayed = incoming
                    start = position
                    position += 1
                }
            }
    }
}

private struct MiniLyricSlide: View, Animatable {
    let previous: MiniLyricLines?
    let current: MiniLyricLines
    let time: TimeInterval
    var position: Double
    let start: Double

    var animatableData: Double {
        get { position }
        set { position = newValue }
    }

    var body: some View {
        let progress = min(1, max(0, position - start))
        let incoming = previous == nil || progress >= 0.5
        let travel = previous == nil ? 1 : abs(2 * progress - 1)
        let visibility = travel * travel * (3 - 2 * travel)
        MiniLyricSlots(lines: incoming ? current : previous ?? current, time: time)
            .scaleEffect(0.96 + 0.04 * travel, anchor: .center)
            .blur(radius: 2.4 * (1 - travel))
            .offset(y: incoming ? 10 * (1 - travel) : -10 * (1 - travel))
            .opacity(visibility)
            .clipped()
    }
}

private struct MiniLyricSlots: View {
    let lines: MiniLyricLines
    var time: TimeInterval = 0

    var body: some View {
        VStack(spacing: 4) {
            KaraokeLyricText(text: lines.primary.isEmpty ? " " : lines.primary,
                             wordStarts: lines.wordStarts, time: time, tint: .white)
                .font(.headline.weight(.semibold))
                .lineLimit(2, reservesSpace: true)
                .accessibilityHidden(lines.primary.isEmpty)
            Text(verbatim: lines.next.isEmpty ? " " : lines.next)
                .font(.headline)
                .foregroundStyle(.secondary)
                .lineLimit(1, reservesSpace: true)
                .accessibilityHidden(lines.next.isEmpty)
        }
        .multilineTextAlignment(.center)
        .truncationMode(.tail)
        .frame(maxWidth: .infinity)
    }
}
