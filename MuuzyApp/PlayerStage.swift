import CoreImage
import ImageIO
import SwiftUI
import UIKit

enum PlayerStage: Int, CaseIterable, Identifiable {
    case cover = 1, ambient, immersive

    var id: Self { self }

    var name: String {
        switch self {
        case .cover: "Classic Cover"
        case .ambient: "Blurred Background"
        case .immersive: "Full-Bleed Artwork"
        }
    }
}

enum MixArtworkEffect: String, CaseIterable, Identifiable {
    case ripple, coverSwitch, rotation, slide, cube

    var id: Self { self }

    var title: String {
        switch self {
        case .ripple: "Water Ripple"
        case .coverSwitch: "Cover Switch"
        case .rotation: "Rotation"
        case .slide: "Slide"
        case .cube: "3D Cube"
        }
    }
}

struct PlayerStageBackdrop: View {
    let stage: PlayerStage
    let artwork: PlayerArtworkSlide
    var blurFullBleed = false
    var mixArtwork: PlayerMixArtwork? = nil

    static let base = Color(white: 0.095)

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .top) {
                Self.base
                if (artwork.hasImage || mixArtwork != nil), stage != .cover {
                    let width = geometry.size.width
                    let height = geometry.size.height
                    let immersive = stage == .immersive
                    let panelHeight = immersive && !blurFullBleed ? min(height, min(width, 520) + 155) : height
                    Group {
                        if let mixArtwork {
                            mixArtwork.backdrop(restoreSharp: immersive && !blurFullBleed)
                        } else {
                            artwork
                        }
                    }
                        .frame(width: width, height: panelHeight, alignment: .top)
                        .blur(radius: mixArtwork != nil || (immersive && !blurFullBleed) ? 0 : 44, opaque: true)
                        .clipped()
                        .overlay { Color.black.opacity(immersive && blurFullBleed ? 0.26 : 0) }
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

    private static let blurCache: NSCache<UIImage, UIImage> = {
        let cache = NSCache<UIImage, UIImage>()
        cache.countLimit = 8
        return cache
    }()
    private static let blurContext = CIContext(options: [.cacheIntermediates: false])
    private static let tintCache: NSCache<UIImage, UIColor> = {
        let cache = NSCache<UIImage, UIColor>()
        cache.countLimit = 12
        return cache
    }()

    static func playbackTint(from image: UIImage) -> Color? {
        if let cached = tintCache.object(forKey: image) { return Color(uiColor: cached) }
        guard let source = image.cgImage else { return nil }
        let size = 20
        var rgb = [UInt8](repeating: 0, count: size * size * 4)
        let sampled = rgb.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: size, height: size, bitsPerComponent: 8,
                                          bytesPerRow: size * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(source, in: CGRect(x: 0, y: 0, width: CGFloat(size), height: CGFloat(size)))
            return true
        }
        guard sampled else { return nil }
        var sum = SIMD3<Double>.zero
        var neutralCount = 0
        var count = 0
        for i in stride(from: 0, to: rgb.count, by: 4) where rgb[i + 3] >= 128 {
            let channels = SIMD3(Double(rgb[i]), Double(rgb[i + 1]), Double(rgb[i + 2])) / Double(rgb[i + 3])
            let spread = max(channels.x, channels.y, channels.z) - min(channels.x, channels.y, channels.z)
            if spread < 0.095 { neutralCount += 1 }
            sum += channels
            count += 1
        }
        guard count > 0 else { return nil }
        let average = sum / Double(count)
        if neutralCount * 2 >= count {
            let gray = (average.x * 0.2126 + average.y * 0.7152 + average.z * 0.0722)
            let tint = UIColor(white: CGFloat(min(0.90, max(0.68, gray))), alpha: 1)
            tintCache.setObject(tint, forKey: image)
            return Color(uiColor: tint)
        }
        let averageColor = UIColor(red: CGFloat(average.x), green: CGFloat(average.y),
                                   blue: CGFloat(average.z), alpha: 1)
        var hue: CGFloat = 0
        var saturation: CGFloat = 0
        var brightness: CGFloat = 0
        guard averageColor.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: nil) else { return nil }
        let tint = UIColor(hue: hue, saturation: min(0.78, saturation * 1.35),
                           brightness: max(0.72, min(0.96, brightness)), alpha: 1)
        tintCache.setObject(tint, forKey: image)
        return Color(uiColor: tint)
    }

    static func blurredMixCover(_ image: UIImage) -> UIImage {
        if let cached = blurCache.object(forKey: image) { return cached }
        guard let source = image.cgImage, max(source.width, source.height) > 0 else { return image }
        let scale = 112.0 / CGFloat(max(source.width, source.height))
        let reduced = CIImage(cgImage: source).transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let blurred = reduced.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 10])
            .cropped(to: reduced.extent)
        guard let result = blurContext.createCGImage(blurred, from: reduced.extent) else { return image }
        let bitmap = UIImage(cgImage: result)
        blurCache.setObject(bitmap, forKey: image)
        return bitmap
    }
}

struct PlayerMixArtwork: View {
    let outgoing: UIImage?
    let incoming: UIImage?
    let playing: Bool
    let spacious: Bool
    let effect: MixArtworkEffect
    let mixID: UUID
    let duration: Double
    let progress: () -> Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var usesFullBleedRipple: Bool {
        spacious && effect == .ripple && !reduceMotion
    }

    var body: some View {
        Group {
            if !usesFullBleedRipple {
                animated { amount in
                    MixArtworkFrame(outgoing: outgoing, incoming: incoming, spacious: spacious,
                                    effect: reduceMotion ? .coverSwitch : effect, amount: amount)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    func backdrop(restoreSharp: Bool) -> some View {
        let fullBleedRipple = restoreSharp && usesFullBleedRipple
        let outgoingTint = restoreSharp && !fullBleedRipple
            ? outgoing.flatMap { PlayerStageBackdrop.playbackTint(from: $0) } : nil
        let incomingTint = restoreSharp && !fullBleedRipple
            ? incoming.flatMap { PlayerStageBackdrop.playbackTint(from: $0) } : nil
        let fadedOutgoing = restoreSharp ? nil : outgoing.map { PlayerStageBackdrop.blurredMixCover($0) }
        let fadedIncoming = restoreSharp ? nil : incoming.map { PlayerStageBackdrop.blurredMixCover($0) }
        return animated { amount in
            GeometryReader { geometry in
                if fullBleedRipple {
                    ZStack {
                        PlayerStageBackdrop.base
                        if let outgoing { backdropImage(outgoing, size: geometry.size) }
                        if let incoming {
                            backdropImage(incoming, size: geometry.size)
                                .mask { MixArtworkPhase.rippleMask(size: geometry.size, progress: amount) }
                        } else {
                            PlayerStageBackdrop.base
                                .mask { MixArtworkPhase.rippleMask(size: geometry.size, progress: amount) }
                        }
                    }
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .distortionEffect(
                        ShaderLibrary.muuzyWaterRipple(
                            .float2(Float(geometry.size.width), Float(geometry.size.height)), .float(Float(amount))
                        ),
                        maxSampleOffset: CGSize(width: 14, height: 14)
                    )
                } else if restoreSharp {
                    cardBackdrop(size: geometry.size, amount: amount,
                                 outgoingTint: outgoingTint, incomingTint: incomingTint)
                } else {
                    blendedBackdrop(size: geometry.size, amount: amount,
                                    fadedOutgoing: fadedOutgoing, fadedIncoming: fadedIncoming)
                }
            }
        }
    }

    private func blendedBackdrop(size: CGSize, amount: Double, fadedOutgoing: UIImage?,
                                 fadedIncoming: UIImage?) -> some View {
        ZStack {
            if let fadedOutgoing {
                backdropImage(fadedOutgoing, size: size)
            }
            if let fadedIncoming {
                backdropImage(fadedIncoming, size: size).opacity(amount)
            } else {
                PlayerStageBackdrop.base.opacity(amount)
            }
        }
    }

    private func cardBackdrop(size: CGSize, amount: Double, outgoingTint: Color?,
                              incomingTint: Color?) -> some View {
        let phase = MixArtworkPhase(amount)
        let outgoingColor = outgoingTint ?? PlayerStageBackdrop.base
        let incomingColor = incomingTint ?? PlayerStageBackdrop.base
        return ZStack {
            LinearGradient(colors: [outgoingColor, incomingColor, PlayerStageBackdrop.base],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            if let outgoing {
                backdropImage(outgoing, size: size).opacity(1 - phase.enter)
            }
            if let incoming {
                backdropImage(incoming, size: size).opacity(phase.exit)
            } else {
                PlayerStageBackdrop.base.opacity(phase.exit)
            }
        }
    }

    private func backdropImage(_ image: UIImage, size: CGSize) -> some View {
        Image(uiImage: image).resizable().scaledToFill()
            .frame(width: size.width, height: size.height).clipped()
    }

    private func animated<Content: View>(@ViewBuilder content: @escaping (Double) -> Content) -> some View {
        MixArtworkAnimation(playing: playing, duration: duration, progress: progress, content: content)
            .id(mixID)
    }
}

private struct MixArtworkPhase {
    let enter: Double
    let effect: Double
    let exit: Double

    init(_ position: Double) {
        enter = Self.ease(position / 0.18)
        effect = min(1, max(0, (position - 0.18) / 0.64))
        exit = Self.ease((position - 0.82) / 0.18)
    }

    static func ease(_ value: Double) -> Double {
        let t = min(1, max(0, value))
        return t * t * (3 - 2 * t)
    }

    static func rippleMask(size: CGSize, progress: Double) -> some View {
        let front = hypot(size.width, size.height) * 0.62 * CGFloat(progress)
        return RadialGradient(colors: [.black, .clear], center: UnitPoint(x: 0.52, y: 0.46),
                              startRadius: max(0, front - 11), endRadius: max(1, front + 11))
            .opacity(progress > 0 ? 1 : 0)
    }
}

private struct MixArtworkAnimation<Content: View>: View {
    let playing: Bool
    let duration: Double
    let progress: () -> Double
    let content: (Double) -> Content
    @State private var amount: Double?

    var body: some View {
        content(amount ?? progress())
            .task(id: playing) {
                let position = progress()
                withAnimation(nil) { amount = position }
                guard playing, position < 1 else { return }
                await Task.yield()
                guard !Task.isCancelled else { return }
                withAnimation(.linear(duration: max(0.01, duration * (1 - position)))) {
                    amount = 1
                }
            }
    }
}

private struct MixArtworkFrame: View, Animatable {
    let outgoing: UIImage?
    let incoming: UIImage?
    let spacious: Bool
    let effect: MixArtworkEffect
    var amount: Double

    var animatableData: Double {
        get { amount }
        set { amount = newValue }
    }

    var body: some View {
        GeometryReader { geometry in
            let phase = MixArtworkPhase(amount)
            let effectPosition = spacious ? phase.effect : amount
            let scale = spacious ? 1 - 0.17 * phase.enter * (1 - phase.exit) : 1
            scene(effect, size: geometry.size, amount: effectPosition, movement: smooth(effectPosition))
                .frame(width: geometry.size.width, height: geometry.size.height)
                .scaleEffect(scale)
                .opacity(spacious ? smooth(amount / 0.06) * (1 - smooth((amount - 0.94) / 0.06)) : 1)
        }
    }

    @ViewBuilder
    private func scene(_ effect: MixArtworkEffect, size: CGSize, amount: Double, movement: Double) -> some View {
        let position = CGFloat(movement)
        switch effect {
        case .coverSwitch:
            blend(size: size, progress: movement).clipShape(RoundedRectangle(cornerRadius: 19))
        case .ripple:
            cover(outgoing, size: size)
                .overlay {
                    cover(incoming, size: size)
                        .mask { MixArtworkPhase.rippleMask(size: size, progress: amount) }
                }
                .distortionEffect(
                    ShaderLibrary.muuzyWaterRipple(.float2(Float(size.width), Float(size.height)), .float(Float(amount))),
                    maxSampleOffset: CGSize(width: 14, height: 14)
                )
                .clipShape(RoundedRectangle(cornerRadius: 19))
        case .rotation:
            rotatingCards(size: size, amount: amount, movement: position)
        case .slide:
            ZStack {
                movingCover(outgoing, size: size)
                    .scaleEffect(CGFloat(1 - smooth((amount - 0.45) / 0.55)))
                    .offset(x: -size.width * 0.29 * position)
                movingCover(incoming, size: size)
                    .scaleEffect(CGFloat(smooth(amount / 0.58)))
                    .offset(x: size.width * 0.29 * (1 - position))
            }
        case .cube:
            ZStack {
                movingCover(outgoing, size: size)
                    .scaleEffect(x: CGFloat(1 - smooth((amount - 0.45) / 0.55)), y: 1, anchor: .trailing)
                    .rotation3DEffect(.degrees(-82 * movement), axis: (x: 0, y: 1, z: 0),
                                      anchor: .trailing, perspective: 0.62)
                    .offset(x: -size.width * 0.24 * position)
                movingCover(incoming, size: size)
                    .scaleEffect(x: CGFloat(smooth(amount / 0.55)), y: 1, anchor: .leading)
                    .rotation3DEffect(.degrees(82 * (1 - movement)), axis: (x: 0, y: 1, z: 0),
                                      anchor: .leading, perspective: 0.62)
                    .offset(x: size.width * 0.24 * (1 - position))
            }
        }
    }

    private func rotatingCards(size: CGSize, amount: Double, movement: CGFloat) -> some View {
        let length = min(size.width, size.height)
        let tilt = sin(Double.pi * Double(movement))
        let spread = CGFloat(tilt)
        let scale = 1 - 0.32 * spread
        return ZStack {
            card(outgoing, side: length)
                .scaleEffect(scale * CGFloat(1 - smooth((amount - 0.50) / 0.50)))
                .rotationEffect(.degrees(-15 * tilt))
                .rotation3DEffect(.degrees(-24 * tilt), axis: (x: 0.14, y: 1, z: 0),
                                  perspective: 0.54)
                .offset(x: -size.width * 0.12 * spread, y: -length * 0.07 * spread)
            card(incoming, side: length)
                .scaleEffect(scale * CGFloat(smooth(amount / 0.44)))
                .rotationEffect(.degrees(17 * tilt))
                .rotation3DEffect(.degrees(21 * tilt), axis: (x: 0.18, y: 1, z: 0),
                                  perspective: 0.54)
                .offset(x: size.width * (0.16 * (1 - movement) + 0.04 * spread),
                        y: length * (0.06 * (1 - movement) + 0.05 * spread))
        }
    }

    private func blend(size: CGSize, progress: Double) -> some View {
        cover(outgoing, size: size)
            .overlay { cover(incoming, size: size).opacity(progress) }
    }

    private func card(_ image: UIImage?, side: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: 19)
        return cover(image, size: CGSize(width: side, height: side))
            .clipShape(shape)
            .overlay { shape.strokeBorder(.white.opacity(0.18), lineWidth: 0.75) }
    }

    private func movingCover(_ image: UIImage?, size: CGSize) -> some View {
        cover(image, size: size).clipShape(RoundedRectangle(cornerRadius: 19))
    }

    private func cover(_ image: UIImage?, size: CGSize) -> some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                ZStack {
                    LinearGradient(colors: [.indigo.opacity(0.45), PlayerStageBackdrop.base],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "music.note")
                        .font(.system(size: 48, weight: .light))
                        .foregroundStyle(.white.opacity(0.60))
                }
            }
        }
            .frame(width: size.width, height: size.height)
            .clipped()
    }

    private func smooth(_ value: Double) -> Double {
        let t = min(1, max(0, value))
        return t * t * (3 - 2 * t)
    }
}

struct PlayerArtworkSlide: View, Animatable {
    let image: UIImage?
    let previous: UIImage?
    var position: CGFloat
    let start: CGFloat
    let direction: CGFloat

    var hasImage: Bool { image != nil || previous != nil }

    var animatableData: CGFloat {
        get { position }
        set { position = newValue }
    }

    var body: some View {
        GeometryReader { geometry in
            let progress = min(1, max(0, position - start))
            let size = geometry.size
            let travel = size.width * 0.3 * direction
            ZStack {
                if let previous, progress < 1 {
                    cover(previous, size: size)
                        .offset(x: -travel * progress)
                        .opacity(1 - progress)
                }
                if let image {
                    cover(image, size: size)
                        .offset(x: travel * (1 - progress))
                        .opacity(progress)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipped()
        }
        .accessibilityHidden(true)
    }

    private func cover(_ image: UIImage, size: CGSize) -> some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFill()
            .frame(width: size.width, height: size.height)
            .clipped()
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
                                Text(stage.name)
                                    .font(.subheadline.weight(.semibold))
                                    .multilineTextAlignment(.center)
                                    .fixedSize(horizontal: false, vertical: true)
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
            .navigationTitle("Player Layout")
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
