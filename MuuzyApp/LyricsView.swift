import SwiftUI

struct LyricsView: View {
    private enum Phase {
        case loading, available(SongLyrics), unavailable, failed
    }

    private struct Lookup: Hashable {
        let hasDuration: Bool
        let attempt: Int
    }

    @ObservedObject var audio: AudioLibrary
    let song: LocalSong
    let tint: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: Phase = .loading
    @State private var attempt = 0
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

            switch phase {
            case .loading:
                ProgressView("Finding lyrics…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .unavailable:
                ContentUnavailableView(
                    "No lyrics found", systemImage: "quote.bubble",
                    description: Text(song.isDemo ? "Midnight Loop is an instrumental demo."
                                      : "LRCLIB couldn’t match this recording. Imported tracks match best with title and artist tags.")
                )
            case .failed:
                ContentUnavailableView {
                    Label("Couldn’t load lyrics", systemImage: "wifi.exclamationmark")
                } description: {
                    Text("Check your connection and try again.")
                } actions: {
                    Button("Retry") { attempt += 1 }
                        .buttonStyle(.bordered)
                }
            case .available(let lyrics):
                lyricSheet(lyrics)
                Link("Lyrics from LRCLIB", destination: LyricsClient.source)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }
        }
        .task(id: Lookup(hasDuration: audio.duration > 0, attempt: attempt)) {
            await loadLyrics(duration: audio.duration)
        }
    }

    private func loadLyrics(duration: TimeInterval) async {
        phase = .loading
        do {
            let lyrics = try await LyricsClient().lyrics(for: song, duration: duration)
            try Task.checkCancellation()
            phase = lyrics.map { .available($0) } ?? .unavailable
        } catch {
            if !Task.isCancelled { phase = .failed }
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
            Text(verbatim: line.text)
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

    private func scroll(to id: Int?, in reader: ScrollViewProxy) {
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.4)) {
            if let id { reader.scrollTo(id, anchor: .center) }
        }
    }
}
