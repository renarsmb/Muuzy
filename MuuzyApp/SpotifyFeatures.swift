import SwiftUI
import WebKit

struct SpotifyFeaturedTrack: Identifiable {
    let id: String
    let title: String
    let artist: String

    var url: URL { URL(string: "https://open.spotify.com/track/\(id)")! }
    private var embedURL: URL { URL(string: "https://open.spotify.com/embed/track/\(id)")! }

    static let picks = [
        Self(id: "0VjIjW4GlUZAMYd2vXMi3b", title: "Blinding Lights", artist: "The Weeknd"),
        Self(id: "5ChkMS8OtdzJeqyybCc9R5", title: "Billie Jean", artist: "Michael Jackson"),
        Self(id: "69kOkLUCkxIZYexIgSG8rq", title: "Get Lucky", artist: "Daft Punk")
    ]

    struct Player: UIViewRepresentable {
        let track: SpotifyFeaturedTrack

        func makeUIView(context: Context) -> WKWebView {
            let config = WKWebViewConfiguration()
            config.allowsInlineMediaPlayback = true
            let view = WKWebView(frame: .zero, configuration: config)
            view.isOpaque = false
            view.scrollView.isScrollEnabled = false
            view.load(URLRequest(url: track.embedURL))
            return view
        }

        func updateUIView(_ uiView: WKWebView, context: Context) {}
    }
}

struct SpotifyFeatures: View {
    @State private var selected: SpotifyFeaturedTrack?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Featured from Spotify")
                .font(.system(.title2, design: .rounded, weight: .black))
                .accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    ForEach(SpotifyFeaturedTrack.picks) { track in
                        Button {
                            selected = track
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "play.circle.fill")
                                    .font(.title2)
                                    .foregroundStyle(.green)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(track.title).font(.subheadline.weight(.semibold))
                                    Text(track.artist).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .padding(12)
                            .playerGlass(cornerRadius: 19, interactive: true)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 3)
            }
            .scrollIndicators(.hidden)
        }
        .sheet(item: $selected) { track in
            VStack(alignment: .leading, spacing: 15) {
                SpotifyFeaturedTrack.Player(track: track)
                    .frame(height: 155)
                    .clipShape(RoundedRectangle(cornerRadius: 18))
                    .accessibilityLabel("Spotify player for \(track.title)")
                Link("Open in Spotify", destination: track.url)
                    .buttonStyle(PlayerGlassButtonStyle())
                Spacer(minLength: 0)
            }
            .padding(22)
            .background { PlayerGlassBackdrop().ignoresSafeArea() }
            .presentationDetents([.medium])
            .presentationDragIndicator(.visible)
        }
    }
}
