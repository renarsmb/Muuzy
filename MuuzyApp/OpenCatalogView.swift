import SwiftUI

struct OpenCatalogView: View {
    @ObservedObject var audio: AudioLibrary
    let query: String
    var popularPreview = false

    @State private var releases: [CatalogRelease] = []
    @State private var matches: [CatalogTrack] = []
    @State private var selected: CatalogRelease?
    @State private var loading = true
    @State private var failed = false
    @State private var reload = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(popularPreview ? "Popular releases" : query.isEmpty ? "Discover free music" : "Free catalog")
                    .font(.system(.title2, design: .rounded, weight: .black))
                    .accessibilityAddTraits(.isHeader)
                if query.isEmpty {
                    Text(popularPreview ? "From the free music catalog" : "Full tracks from Internet Archive")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            if loading {
                ProgressView("Finding music")
            } else if failed {
                Text("Couldn’t reach the music catalog.").foregroundStyle(.secondary)
                Button("Try Again") { reload += 1 }
                    .buttonStyle(PlayerGlassButtonStyle())
            } else if releases.isEmpty {
                Text("No releases found. Try an artist, release title, or genre.")
                    .foregroundStyle(.secondary)
            } else if popularPreview {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 13) {
                        ForEach(releases.prefix(8)) { album in
                            Button { selected = album } label: { releaseCover(album) }
                                .buttonStyle(.plain)
                                .accessibilityHint("Shows playable tracks")
                        }
                    }
                    .padding(.bottom, 3)
                }
            } else {
                LazyVStack(alignment: .leading, spacing: 7) {
                    if !matches.isEmpty {
                        Text("Songs").font(.headline).accessibilityAddTraits(.isHeader)
                        ForEach(matches) { track in
                            HStack {
                                Button {
                                    audio.playOpenTrack(track, queue: matches)
                                } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(track.title).font(.subheadline.weight(.semibold))
                                        Text(track.artist).font(.caption).foregroundStyle(.secondary)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.vertical, 6)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .disabled(audio.offlineMode && !audio.isDownloaded(track))
                                OfflineTrackButton(audio: audio, track: track)
                                QueuePlacementMenu(title: track.title) {
                                    audio.enqueue(audio.catalogSong(track), at: $0)
                                }
                                .disabled(audio.offlineMode && !audio.isDownloaded(track))
                            }
                            .padding(.leading, 9)
                        }
                        Text("Releases").font(.headline).accessibilityAddTraits(.isHeader)
                    }
                    ForEach(releases) { album in
                        Button { selected = album } label: { releaseRow(album) }
                            .buttonStyle(.plain)
                            .accessibilityHint("Shows playable tracks")
                    }
                }
            }
        }
        .task(id: SearchKey(query: query, reload: reload)) { await findReleases() }
        .sheet(item: $selected) { album in
            CatalogReleaseView(album: album, audio: audio) { track, queue in
                audio.playOpenTrack(track, queue: queue)
                selected = nil
            }
        }
    }

    private struct SearchKey: Hashable {
        let query: String
        let reload: Int
    }

    private func findReleases() async {
        loading = true
        failed = false
        matches = []
        do {
            if !query.isEmpty { try await Task.sleep(for: .milliseconds(350)) }
            let matches = try await OpenMusicCatalog().releases(matching: query)
            try Task.checkCancellation()
            releases = matches
            loading = false
            if !popularPreview, !query.isEmpty {
                let found = await OpenMusicCatalog().matchingTracks(in: matches, query: query)
                if !Task.isCancelled { self.matches = found }
            }
        } catch {
            if !Task.isCancelled {
                loading = false
                failed = true
            }
        }
    }

    private func releaseCover(_ album: CatalogRelease) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            CatalogArtwork(url: album.artworkURL)
                .frame(width: 138, height: 138)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            Text(album.title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(2, reservesSpace: true)
            Text(album.artist)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(width: 138, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func releaseRow(_ album: CatalogRelease) -> some View {
        HStack(spacing: 12) {
            CatalogArtwork(url: album.artworkURL)
                .frame(width: 50, height: 50)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 4) {
                Text(album.title).font(.headline).lineLimit(2)
                Text("\(album.artist) · \(album.licenseLabel)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").foregroundStyle(.secondary).accessibilityHidden(true)
        }
        .padding(9)
        .contentShape(Rectangle())
        .playerGlass(cornerRadius: 22, interactive: true)
    }
}

private struct CatalogReleaseView: View {
    let album: CatalogRelease
    @ObservedObject var audio: AudioLibrary
    let onPlay: (CatalogTrack, [CatalogTrack]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var tracks: [CatalogTrack] = []
    @State private var loading = true
    @State private var failed = false
    @State private var reload = 0

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 15) {
                        CatalogArtwork(url: album.artworkURL)
                            .frame(width: 76, height: 76)
                            .clipShape(RoundedRectangle(cornerRadius: 13))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(album.title).font(.headline)
                            Text(album.artist)
                            Text("\(album.licenseLabel) · Internet Archive")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if let first = tracks.first(where: { !audio.offlineMode || audio.isDownloaded($0) }) {
                        Button { onPlay(first, tracks) } label: {
                            Label("Play Release", systemImage: "play.fill")
                        }
                    }
                }
                Section("Tracks") {
                    if loading {
                        ProgressView("Loading tracks")
                    } else if failed {
                        Text("Couldn’t load this release.").foregroundStyle(.secondary)
                        Button("Try Again") { reload += 1 }
                    } else if tracks.isEmpty {
                        Text("This release has no playable audio files.").foregroundStyle(.secondary)
                    } else {
                        ForEach(tracks) { track in
                            HStack {
                                Button {
                                    onPlay(track, tracks)
                                } label: {
                                    Label {
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(track.title).foregroundStyle(.primary)
                                            if track.artist != album.artist {
                                                Text(track.artist).font(.caption).foregroundStyle(.secondary)
                                            }
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .contentShape(Rectangle())
                                    } icon: {
                                        Image(systemName: "play.fill").foregroundStyle(.tint)
                                    }
                                    .frame(minHeight: 44)
                                }
                                .buttonStyle(.borderless)
                                .disabled(audio.offlineMode && !audio.isDownloaded(track))
                                OfflineTrackButton(audio: audio, track: track)
                                QueuePlacementMenu(title: track.title) {
                                    audio.enqueue(audio.catalogSong(track), at: $0)
                                }
                                .disabled(audio.offlineMode && !audio.isDownloaded(track))
                            }
                            .modifier(SongSwipeActions(audio: audio, song: audio.catalogSong(track)))
                        }
                    }
                }
            }
            .glassListBackground()
            .navigationTitle("Release")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
        .task(id: reload) {
            loading = true
            failed = false
            do {
                let found = try await OpenMusicCatalog().tracks(in: album)
                try Task.checkCancellation()
                tracks = found
                loading = false
            } catch {
                if !Task.isCancelled {
                    failed = true
                    loading = false
                }
            }
        }
        .modifier(DownloadToast(audio: audio))
    }
}

private struct OfflineTrackButton: View {
    @ObservedObject var audio: AudioLibrary
    let track: CatalogTrack

    var body: some View {
        if audio.isDownloaded(track) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.secondary)
                .frame(width: 44, height: 44)
                .accessibilityLabel("Available offline")
        } else {
            Button { audio.keepOffline(track) } label: {
                Image(systemName: "arrow.down.circle")
                    .font(.title3)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.borderless)
            .disabled(audio.downloading.contains(track.id))
            .accessibilityLabel("Save \(track.title) offline")
        }
    }

}

struct CatalogArtwork: View {
    let url: URL

    var body: some View {
        AsyncImage(url: url) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill()
            } else {
                ZStack {
                    Color(red: 0.79, green: 0.70, blue: 1)
                    Image(systemName: "music.note")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.black.opacity(0.75))
                }
            }
        }
        .clipped()
        .accessibilityHidden(true)
    }
}
