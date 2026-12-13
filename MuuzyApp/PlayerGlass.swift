import SwiftUI

extension View {
    func playerBackSwipe(_ action: @escaping () -> Void) -> some View {
        overlay(alignment: .leading) {
            Color.clear
                .frame(width: 18)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 14).onEnded { drag in
                    let translation = drag.translation
                    if translation.width > abs(translation.height) * 1.4,
                       translation.width >= 55 ||
                       (translation.width >= 24 && drag.predictedEndTranslation.width >= 100) {
                        action()
                    }
                })
                .accessibilityHidden(true)
        }
    }

    func playerGlass(cornerRadius: CGFloat, interactive: Bool = false, tint: Color? = nil) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let glass = tint.map { Glass.regular.tint($0) } ?? .regular
        return glassEffect(interactive ? glass.interactive() : glass, in: shape)
    }

    func pairedGlass(spacing: CGFloat = 12) -> some View {
        GlassEffectContainer(spacing: spacing) { self }
    }

    func playerGlassCircle(tint: Color? = nil) -> some View {
        let glass = tint.map { Glass.regular.tint($0) } ?? .regular
        return glassEffect(glass.interactive(), in: Circle())
            .contentShape(Circle())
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
