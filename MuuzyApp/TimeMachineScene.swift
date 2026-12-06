import SwiftUI

struct TimeMachineScene: View {
    let yearLabel: String
    let track: EraTrack?
    let onSelect: (EraTrack) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric(relativeTo: .title2) private var titleHeight = 58.0

    private let blueInk = Color(red: 0.13, green: 0.23, blue: 0.54)
    private let midnight = Color(red: 0.08, green: 0.13, blue: 0.29)
    private var foreground: Color { colorScheme == .dark ? .white : midnight }

    var body: some View {
        let frame = RoundedRectangle(cornerRadius: 28)
        ZStack(alignment: .bottom) {
            sky

            HStack(alignment: .top, spacing: 9) {
                Image("TimeBooth")
                    .resizable()
                    .interpolation(.none)
                    .scaledToFit()
                    .frame(width: 105)
                    .padding(.top, 14)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 15) {
                    PixelTimeMachineTitle(
                        top: colorScheme == .dark ? .white : Color(red: 0.04, green: 0.48, blue: 0.67),
                        bottom: colorScheme == .dark ? Color(red: 0.56, green: 0.76, blue: 1) : blueInk
                    )
                    .frame(height: titleHeight)
                    .accessibilityLabel("Time Machine")
                    .accessibilityAddTraits(.isHeader)

                    if let track {
                        featured(track)
                    } else {
                        Text(yearLabel)
                            .font(.system(.title3, design: .monospaced, weight: .heavy))
                            .foregroundStyle(foreground)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 12)
            .padding(.top, 22)
            .padding(.bottom, 53)

            Image("TimeClouds")
                .resizable()
                .scaledToFill()
                .frame(height: 76)
                .clipped()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .clipShape(frame)
        .overlay {
            frame.strokeBorder(blueInk, lineWidth: 2)
                .allowsHitTesting(false)
        }
    }

    private var sky: some View {
        let night = colorScheme == .dark
        return LinearGradient(
            colors: night
                ? [midnight, Color(red: 0.21, green: 0.29, blue: 0.50)]
                : [Color(red: 0.72, green: 0.86, blue: 0.93), Color(red: 0.88, green: 0.94, blue: 0.97)],
            startPoint: .topLeading, endPoint: .bottomTrailing
        )
        .accessibilityHidden(true)
    }

    private func featured(_ track: EraTrack) -> some View {
        Button {
            onSelect(track)
        } label: {
            HStack(alignment: .center, spacing: 9) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 17, weight: .black))
                    .foregroundStyle(foreground)
                    .frame(width: 44, height: 44)
                    .playerGlass(cornerRadius: 22, interactive: true,
                                 tint: Color(red: 0.16, green: 0.64, blue: 0.88).opacity(0.30))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(track.year))
                        .font(.system(.caption, design: .monospaced, weight: .bold))
                    Text(track.title)
                        .font(.system(.headline, design: .monospaced, weight: .heavy))
                    Text(track.artist)
                        .font(.system(.caption, design: .monospaced, weight: .semibold))
                }
            }
            .foregroundStyle(foreground)
            .frame(minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Searches for the track in Muuzy")
    }
}

private struct PixelTimeMachineTitle: View {
    let top: Color
    let bottom: Color

    private static let glyphs: [Character: [UInt8]] = [
        "A": [14, 17, 17, 31, 17, 17, 17],
        "C": [15, 16, 16, 16, 16, 16, 15],
        "E": [31, 16, 16, 30, 16, 16, 31],
        "H": [17, 17, 17, 31, 17, 17, 17],
        "I": [31, 4, 4, 4, 4, 4, 31],
        "M": [17, 27, 21, 21, 17, 17, 17],
        "N": [17, 25, 21, 19, 17, 17, 17],
        "T": [31, 4, 4, 4, 4, 4, 4]
    ]

    var body: some View {
        Canvas { context, size in
            let pixel = min(size.width / 42, size.height / 16)
            guard pixel > 0 else { return }
            for (row, line) in ["TIME", "MACHINE"].enumerated() {
                var path = Path()
                for (column, letter) in line.enumerated() {
                    guard let bits = Self.glyphs[letter] else { continue }
                    for (y, mask) in bits.enumerated() {
                        for x in 0..<5 where mask & (1 << (4 - x)) != 0 {
                            path.addRect(CGRect(x: CGFloat(column * 6 + x) * pixel,
                                                y: CGFloat(row * 9 + y) * pixel,
                                                width: pixel, height: pixel))
                        }
                    }
                }
                context.fill(path, with: .color(row == 0 ? top : bottom))
            }
        }
        .accessibilityElement(children: .ignore)
    }
}
