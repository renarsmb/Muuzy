import SwiftUI
import UIKit

struct ThemeCanvas: View {
    let theme: PlayerTheme
    @ObservedObject var audio: AudioLibrary
    let artwork: AnyView
    var editing = false
    var selected: UUID?
    var onSelect: ((UUID?) -> Void)?
    var onChange: ((ThemeElement) -> Void)?

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                theme.background.color
                    .onTapGesture { if editing { onSelect?(nil) } }
                if let photo = theme.backgroundPhoto {
                    ThemePhoto(data: photo)
                        .allowsHitTesting(false)
                }
                ForEach(theme.elements.filter { !$0.hidden }) { element in
                    ThemeCanvasItem(element: element, audio: audio, artwork: artwork,
                                    size: geometry.size, editing: editing,
                                    selected: selected == element.id, onSelect: onSelect,
                                    onChange: onChange)
                }
            }
            .coordinateSpace(name: "theme canvas")
            .clipped()
        }
        .aspectRatio(0.73, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }
}

private struct ThemeCanvasItem: View {
    let element: ThemeElement
    @ObservedObject var audio: AudioLibrary
    let artwork: AnyView
    let size: CGSize
    let editing: Bool
    let selected: Bool
    let onSelect: ((UUID?) -> Void)?
    let onChange: ((ThemeElement) -> Void)?
    @GestureState private var offset: CGSize = .zero
    @GestureState private var resize: CGSize = .zero
    @State private var scrubbing = false
    @State private var scrubPosition = 0.0

    private var frame: CGSize {
        CGSize(width: max(size.width * element.width + resize.width, size.width * 0.10),
               height: max(size.height * element.height + resize.height, size.height * 0.07))
    }

    var body: some View {
        Group {
            if editing {
                styled
                    .contentShape(Rectangle())
                    .onTapGesture { onSelect?(element.id) }
                    .gesture(move)
                    .overlay { if selected { selectionBorder } }
            } else if element.action != .none {
                Button {
                    if audio.selected != nil { element.action.perform(on: audio) }
                } label: {
                    styled.contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(element.action.rawValue)
                .disabled(audio.selected == nil)
            } else {
                styled
            }
        }
        .rotationEffect(.degrees(element.rotation))
        .position(x: size.width * element.x + offset.width + resize.width / 2,
                  y: size.height * element.y + offset.height + resize.height / 2)
    }

    private var styled: some View {
        content
            .frame(width: frame.width, height: frame.height)
            .background {
                if element.glossy == true {
                    shape.fill(RadialGradient(
                        colors: [.white.opacity(0.94), element.fill.color, element.fill.color.opacity(0.4), .black],
                        center: .init(x: 0.33, y: 0.25), startRadius: 0,
                        endRadius: max(frame.width, frame.height) * 0.78
                    ))
                    .overlay { shape.stroke(.white.opacity(0.67), lineWidth: 2) }
                    .shadow(color: element.fill.color.opacity(0.5), radius: 5)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                } else {
                    shape.fill(element.fill.color).accessibilityHidden(true)
                }
            }
            .foregroundStyle(element.tint.color)
            .opacity(element.opacity)
    }

    @ViewBuilder
    private var content: some View {
        switch element.kind {
        case .artwork:
            if let data = element.artwork {
                ThemePhoto(data: data)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .accessibilityLabel("Artwork")
            } else {
                artwork
                    .frame(width: max(frame.width, 1), height: max(frame.height, 1))
                    .clipped()
                    .allowsHitTesting(false)
            }
        case .title:
            label(audio.selected?.title ?? "Choose a song")
        case .artist:
            label(audio.selected?.artist ?? "Import audio from Library")
        case .time:
            label(formatted(scrubbing ? scrubPosition : audio.time))
        case .duration:
            label(formatted(audio.duration))
        case .text:
            label(element.text)
        case .progress:
            if editing || element.action != .none {
                ProgressView(value: audio.time, total: max(audio.duration, 0.01))
                    .tint(element.tint.color)
                    .padding(.horizontal, 4)
                    .allowsHitTesting(false)
            } else {
                Slider(value: Binding(
                    get: { scrubbing ? scrubPosition : audio.time },
                    set: {
                        scrubPosition = $0
                        if !scrubbing { audio.seek(to: $0) }
                    }
                ), in: 0...max(audio.duration, 0.01)) { changing in
                    if changing {
                        scrubPosition = audio.time
                        scrubbing = true
                    } else {
                        audio.seek(to: scrubPosition)
                        scrubbing = false
                    }
                }
                .accessibilityLabel("Playback position")
                .tint(element.tint.color)
                .disabled(audio.duration <= 0)
            }
        case .mixStatus:
            if let name = audio.mixName, let position = audio.queuePosition {
                label(audio.mixingInto.map { "Mixing into \($0)" }
                      ?? "\(name) · \(position + 1) of \(audio.queueCount)")
            } else if editing {
                label("Mix status")
            }
        case .control:
            let follows = element.followsAction && element.action != .none
            let symbol = follows
                ? (element.action == .playPause && audio.isPlaying ? "pause.fill" : element.action.symbol)
                : element.symbol
            Image(systemName: symbol)
                .resizable()
                .scaledToFit()
                .fontWeight(.bold)
                .padding(frame.height * 0.23)
                .accessibilityHidden(true)
        case .sticker:
            Image(systemName: element.symbol)
                .resizable()
                .scaledToFit()
                .padding(4)
                .accessibilityLabel("Sticker")
        case .shape:
            Color.clear.accessibilityHidden(true)
        }
    }

    private func label(_ value: String) -> some View {
        Text(value)
            .font(.system(size: element.fontSize * min(size.width / 350, 1.4),
                          weight: .bold, design: element.typeface.design))
            .lineLimit(2)
            .minimumScaleFactor(0.5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 3)
    }

    private var shape: AnyShape {
        switch element.shape {
        case .pill: AnyShape(Capsule())
        case .rectangle: AnyShape(RoundedRectangle(cornerRadius: 12))
        case .circle: AnyShape(Ellipse())
        case .diamond: AnyShape(ThemeDiamond())
        }
    }

    private var move: some Gesture {
        DragGesture(coordinateSpace: .named("theme canvas"))
            .updating($offset) { value, state, _ in state = value.translation }
            .onChanged { _ in
                if !selected { onSelect?(element.id) }
            }
            .onEnded { value in
                guard size.width > 0, size.height > 0 else { return }
                var moved = element
                moved.x += Double(value.translation.width / size.width)
                moved.y += Double(value.translation.height / size.height)
                moved.keepOnCanvas()
                onChange?(moved)
            }
    }

    private var selectionBorder: some View {
        Rectangle()
            .strokeBorder(.blue, style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
            .allowsHitTesting(false)
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 12, weight: .bold))
                    .frame(width: 27, height: 27)
                    .foregroundStyle(.white)
                    .background(.blue, in: Circle())
                    .padding(7)
                    .offset(x: 18, y: 18)
                    .highPriorityGesture(resizeGesture)
                    .accessibilityLabel("Resize handle")
            }
    }

    private var resizeGesture: some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named("theme canvas"))
            .updating($resize) { value, state, _ in state = value.translation }
            .onEnded { value in
                guard size.width > 0, size.height > 0 else { return }
                var resized = element
                let widthDelta = Double(value.translation.width / size.width)
                let heightDelta = Double(value.translation.height / size.height)
                resized.width += widthDelta
                resized.height += heightDelta
                resized.x += widthDelta * 0.5
                resized.y += heightDelta * 0.5
                resized.keepOnCanvas()
                onChange?(resized)
            }
    }

    private func formatted(_ interval: Double) -> String {
        let seconds = Int(interval.rounded(.down))
        return "\(seconds / 60):\(String(format: "%02d", seconds % 60))"
    }
}

private struct ThemeDiamond: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
        path.closeSubpath()
        return path
    }
}

private struct ThemePhoto: View {
    let data: Data
    @State private var image: UIImage?

    var body: some View {
        GeometryReader { geometry in
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .clipped()
            }
        }
        .task(id: data) { image = UIImage(data: data) }
    }
}
