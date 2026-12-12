import ImageIO
import SwiftUI
import UIKit

enum PlayerStage: Int, CaseIterable, Identifiable {
    case cover = 1, ambient, immersive

    var id: Self { self }
    var title: String { "Stage \(rawValue)" }

    var name: String {
        switch self {
        case .cover: "Cover"
        case .ambient: "Blurred Artwork"
        case .immersive: "Full-Bleed Artwork"
        }
    }
}

struct PlayerStageBackdrop: View {
    let stage: PlayerStage
    let artwork: UIImage?

    static let base = Color(white: 0.095)

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .top) {
                Self.base
                if let artwork, stage != .cover {
                    let width = geometry.size.width
                    let height = geometry.size.height
                    let immersive = stage == .immersive
                    let panelHeight = immersive ? min(height, min(width, 520) + 155) : height
                    Image(uiImage: artwork)
                        .resizable()
                        .scaledToFill()
                        .frame(width: width, height: panelHeight, alignment: .top)
                        .clipped()
                        .blur(radius: immersive ? 0 : 44, opaque: true)
                        .overlay {
                            LinearGradient(stops: [
                                .init(color: .black.opacity(0.42), location: 0),
                                .init(color: .black.opacity(0.08), location: 0.28),
                                .init(color: .black.opacity(0.29), location: 0.58),
                                .init(color: Self.base, location: 0.99)
                            ], startPoint: .top, endPoint: .bottom)
                        }
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
            .clipped()
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    static func thumbnail(from data: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1280
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
}

struct PlayerStagePicker: View {
    @Binding var selection: PlayerStage
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(PlayerStage.allCases) { stage in
                        Button {
                            selection = stage
                        } label: {
                            VStack(spacing: 8) {
                                StagePreview(stage: stage)
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 13)
                                            .strokeBorder(selection == stage ? Color.accentColor : .white.opacity(0.13),
                                                          lineWidth: selection == stage ? 2 : 1)
                                    }
                                    .accessibilityHidden(true)
                                Text(stage.title).font(.subheadline.weight(.semibold))
                                Text(stage.name)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.bottom, 8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selection == stage ? .isSelected : [])
                    }
                }
                .frame(maxWidth: 520)
                .padding(18)
                .frame(maxWidth: .infinity)
            }
            .background { PlayerStageBackdrop.base.ignoresSafeArea() }
            .navigationTitle("Player Stage")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

private struct StagePreview: View {
    let stage: PlayerStage

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .top) {
                PlayerStageBackdrop.base
                if stage == .ambient {
                    artwork.blur(radius: 14).opacity(0.72)
                } else if stage == .immersive {
                    artwork.frame(height: width * 1.16)
                        .mask(LinearGradient(stops: [.init(color: .black, location: 0.58),
                                                     .init(color: .clear, location: 1)],
                                             startPoint: .top, endPoint: .bottom))
                }
                VStack(spacing: width * 0.07) {
                    ZStack(alignment: .bottomLeading) {
                        if stage != .immersive { artwork.clipShape(RoundedRectangle(cornerRadius: 6)) }
                        else { Color.clear }
                        Capsule().fill(.white).frame(width: width * 0.4, height: 3).padding(5)
                    }
                    .frame(height: width * 0.82)
                    Capsule().fill(.white.opacity(0.28)).frame(height: 2)
                    HStack(spacing: 4) {
                        Circle().fill(.white.opacity(0.3)).frame(width: width * 0.13)
                        Circle().fill(.white.opacity(0.48)).frame(width: width * 0.18)
                        Circle().fill(.white.opacity(0.3)).frame(width: width * 0.13)
                    }
                    .frame(height: width * 0.18)
                    RoundedRectangle(cornerRadius: 5).fill(.white.opacity(0.12)).frame(height: width * 0.24)
                }
                .padding(width * 0.10)
                .padding(.top, width * 0.08)
            }
        }
        .aspectRatio(0.56, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 13))
    }

    private var artwork: some View {
        LinearGradient(colors: [.white.opacity(0.80), Color(white: 0.34), Color(white: 0.07)],
                       startPoint: .topTrailing, endPoint: .bottomLeading)
    }
}
