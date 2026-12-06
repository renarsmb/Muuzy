import Combine
import SwiftUI
import UIKit

enum ThemeAction: String, Codable, CaseIterable, Identifiable {
    case none = "No action"
    case playPause = "Play / Pause"
    case next = "Next track"
    case previous = "Previous track"
    case backTen = "Back 10 seconds"
    case forwardTen = "Forward 10 seconds"
    case restart = "Restart track"

    var id: Self { self }

    var symbol: String {
        switch self {
        case .none: "hand.tap"
        case .playPause: "play.fill"
        case .next: "forward.end.fill"
        case .previous: "backward.end.fill"
        case .backTen: "gobackward.10"
        case .forwardTen: "goforward.10"
        case .restart: "arrow.counterclockwise"
        }
    }

    @MainActor
    func perform(on audio: AudioLibrary) {
        audio.refresh()
        switch self {
        case .none: break
        case .playPause: audio.togglePlayback()
        case .next: audio.step(by: 1)
        case .previous: audio.step(by: -1)
        case .backTen: audio.seek(to: audio.time - 10)
        case .forwardTen: audio.seek(to: min(audio.time + 10, max(audio.duration - 0.05, 0)))
        case .restart: audio.seek(to: 0)
        }
    }
}

enum ThemeElementKind: String, Codable, CaseIterable, Identifiable {
    case artwork = "Artwork"
    case title = "Song title"
    case artist = "Artist"
    case progress = "Progress"
    case time = "Elapsed time"
    case duration = "Track duration"
    case mixStatus = "Mix status"
    case control = "Control"
    case sticker = "Sticker"
    case shape = "Shape"
    case text = "Text"

    var id: Self { self }
}

enum ThemeTypeface: String, Codable, CaseIterable, Identifiable {
    case rounded = "Rounded", mono = "Monospace", serif = "Serif", system = "System"
    var id: Self { self }

    var design: Font.Design {
        switch self {
        case .rounded: .rounded
        case .mono: .monospaced
        case .serif: .serif
        case .system: .default
        }
    }
}

enum ThemeShape: String, Codable, CaseIterable, Identifiable {
    case pill = "Pill", rectangle = "Rounded rectangle", circle = "Circle", diamond = "Diamond"
    var id: Self { self }
}

struct ThemeColor: Codable, Equatable {
    var red: Double
    var green: Double
    var blue: Double
    var alpha: Double = 1

    static let white = Self(red: 1, green: 1, blue: 1)
    static let dark = Self(red: 0.10, green: 0.10, blue: 0.14)
    static let mint = Self(red: 0.37, green: 0.90, blue: 0.94)
    static let violet = Self(red: 0.79, green: 0.70, blue: 1)
    static let clear = Self(red: 0, green: 0, blue: 0, alpha: 0)

    var color: Color { Color(red: red, green: green, blue: blue, opacity: alpha) }

    init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    @MainActor
    init(_ color: Color) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        self.init(red: r, green: g, blue: b, alpha: a)
    }
}

struct ThemeElement: Codable, Identifiable, Equatable {
    var id = UUID()
    var kind: ThemeElementKind
    var x: Double = 0.5
    var y: Double = 0.5
    var width: Double = 0.27
    var height: Double = 0.11
    var rotation: Double = 0
    var opacity: Double = 1
    var hidden = false
    var tint: ThemeColor = .white
    var fill: ThemeColor = .clear
    var typeface: ThemeTypeface = .rounded
    var shape: ThemeShape = .rectangle
    var fontSize: Double = 22
    var text = "New text"
    var symbol = "sparkles"
    var followsAction = true
    var action: ThemeAction = .none
    var artwork: Data?
    var glossy: Bool?

    mutating func keepOnCanvas() {
        width = min(max(width, 0.10), 1)
        height = min(max(height, 0.07), 1)
        x = min(max(x, width / 2), 1 - width / 2)
        y = min(max(y, height / 2), 1 - height / 2)
    }
}

struct PlayerTheme: Identifiable, Codable, Equatable {
    var id = UUID()
    var name = "My Theme"
    var background: ThemeColor = .dark
    var backgroundPhoto: Data?
    var elements: [ThemeElement]

    static func starter(controls: [ThemeAction]) -> Self {
        var elements = [
            ThemeElement(kind: .artwork, y: 0.25, width: 0.91, height: 0.44),
            ThemeElement(kind: .title, y: 0.49, width: 0.88, height: 0.10, tint: .mint, fontSize: 33),
            ThemeElement(kind: .artist, y: 0.57, width: 0.88, height: 0.07, fontSize: 17),
            ThemeElement(kind: .progress, y: 0.69, width: 0.87, height: 0.09, tint: .mint),
            ThemeElement(kind: .time, x: 0.16, y: 0.76, width: 0.21, height: 0.07, typeface: .mono, fontSize: 12),
            ThemeElement(kind: .duration, x: 0.85, y: 0.76, width: 0.20, height: 0.07, typeface: .mono, fontSize: 12),
            ThemeElement(kind: .mixStatus, y: 0.97, width: 0.86, height: 0.07, fontSize: 13)
        ]
        for (index, action) in controls.enumerated() {
            let isPlay = action == .playPause
            elements.append(ThemeElement(kind: .control, x: 0.22 + Double(index) * 0.28,
                                         y: 0.86, width: isPlay ? 0.24 : 0.18, height: isPlay ? 0.17 : 0.11,
                                         tint: .dark, fill: isPlay ? .mint : .violet,
                                         shape: isPlay ? .circle : .pill, action: action, glossy: isPlay))
        }
        elements.indices.forEach { elements[$0].keepOnCanvas() }
        return PlayerTheme(elements: elements)
    }
}

final class PlayerThemeStore: ObservableObject {
    struct Collection: Codable {
        var themes: [PlayerTheme] = []
        var drafts: [PlayerTheme] = []
        var active: UUID?
    }

    @Published private(set) var collection: Collection = .init()
    private let file: URL?

    var activeTheme: PlayerTheme? { collection.themes.first { $0.id == collection.active } }

    init(file: URL? = nil) {
        let support = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                   appropriateFor: nil, create: true)
        self.file = file ?? support?.appending(path: "PlayerThemes.json")
        if let source = self.file, let data = try? Data(contentsOf: source),
           let saved = try? JSONDecoder().decode(Collection.self, from: data) {
            collection = saved
        }
    }

    func apply(_ theme: PlayerTheme) throws {
        var next = collection
        next.themes.removeAll { $0.id == theme.id }
        next.themes.insert(theme, at: 0)
        next.drafts.removeAll { $0.id == theme.id }
        next.active = theme.id
        try save(next)
    }

    func draft(_ theme: PlayerTheme) throws {
        var next = collection
        next.drafts.removeAll { $0.id == theme.id }
        next.drafts.insert(theme, at: 0)
        try save(next)
    }

    func deleteDraft(_ id: UUID) throws {
        var next = collection
        next.drafts.removeAll { $0.id == id }
        try save(next)
    }

    func useEraLayout() throws {
        var next = collection
        next.active = nil
        try save(next)
    }

    private func save(_ next: Collection) throws {
        guard let file else { throw CocoaError(.fileNoSuchFile) }
        let data = try JSONEncoder().encode(next)
        try data.write(to: file, options: .atomic)
        collection = next
    }
}
