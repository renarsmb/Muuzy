import SwiftUI

extension View {
    @ViewBuilder
    func playerGlass(cornerRadius: CGFloat, interactive: Bool = false, tint: Color? = nil) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            let glass = tint.map { Glass.regular.tint($0) } ?? .regular
            glassEffect(interactive ? glass.interactive() : glass, in: shape)
        } else {
            glassMaterial(in: shape, tint: tint)
        }
        #else
        glassMaterial(in: shape, tint: tint)
        #endif
    }

    private func glassMaterial(in shape: RoundedRectangle, tint: Color?) -> some View {
        background {
            shape.fill(.regularMaterial)
                .overlay {
                    shape.fill(tint ?? .clear)
                }
        }
        .overlay {
            shape.strokeBorder(.white.opacity(0.38), lineWidth: 1)
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    func pairedGlass(spacing: CGFloat = 12) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { self }
        } else {
            self
        }
        #else
        self
        #endif
    }

    func glassListBackground() -> some View {
        scrollContentBackground(.hidden)
            .background { PlayerGlassBackdrop().ignoresSafeArea() }
    }
}

struct PlayerGlassButtonStyle: ButtonStyle {
    var tint: Color? = nil

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.primary)
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .contentShape(Capsule())
            .playerGlass(cornerRadius: 22, interactive: true, tint: tint)
            .opacity(configuration.isPressed ? 0.83 : 1)
    }
}

struct PlayerGlassBackdrop: View {
    var accent = Color(red: 0.35, green: 0.67, blue: 1)
    @Environment(\.colorScheme) private var colorScheme

    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        ZStack {
            LinearGradient(
                colors: isDark
                    ? [Color(red: 0.09, green: 0.10, blue: 0.15), Color(red: 0.045, green: 0.049, blue: 0.062)]
                    : [Color(red: 0.87, green: 0.91, blue: 0.99), Color(red: 0.97, green: 0.97, blue: 0.99)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            RadialGradient(
                colors: [accent.opacity(isDark ? 0.12 : 0.22), .clear],
                center: .init(x: 0.95, y: 0.23), startRadius: 8, endRadius: 300
            )
            RadialGradient(
                colors: [Color(red: 0.61, green: 0.49, blue: 1).opacity(isDark ? 0.16 : 0.21), .clear],
                center: .init(x: 0.18, y: 0.84), startRadius: 3, endRadius: 330
            )
            RadialGradient(
                colors: [Color(red: 0.33, green: 0.86, blue: 1).opacity(isDark ? 0.09 : 0.16), .clear],
                center: .init(x: 0.91, y: 0.85), startRadius: 0, endRadius: 250
            )
        }
        .accessibilityHidden(true)
    }
}
