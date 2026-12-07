import Foundation
import Combine

enum MixCurve: String, Codable, CaseIterable, Identifiable {
    case equalPower = "Equal power"
    case linear = "Linear"
    case fadeThrough = "Dip"
    case cut = "Cut"

    var id: Self { self }

    func volumes(at progress: Double) -> (outgoing: Float, incoming: Float) {
        let p = min(max(progress, 0), 1)
        switch self {
        case .equalPower: return (Float(cos(p * .pi / 2)), Float(sin(p * .pi / 2)))
        case .linear: return (Float(1 - p), Float(p))
        case .fadeThrough: return (Float(max(1 - 2 * p, 0)), Float(max(2 * p - 1, 0)))
        case .cut: return p < 1 ? (1, 0) : (0, 1)
        }
    }
}

enum MixEffect: String, Codable, CaseIterable, Identifiable {
    case none = "None"
    case bassSwap = "Bass swap"
    case filterRise = "Filter rise"

    var id: Self { self }

    func filters(at progress: Double) -> (outgoing: Float?, incoming: Float?) {
        let p = Float(min(max(progress, 0), 1))
        switch self {
        case .none: return (nil, nil)
        case .bassSwap:
            return (25 + 180 * min(p * 2, 1), 25 + 180 * min((1 - p) * 2, 1))
        case .filterRise:
            return (25 + 1_000 * p * p, 25 + 800 * (1 - p) * (1 - p))
        }
    }
}

struct MixTransition: Codable, Equatable {
    var automatic = true
    var duration = 6.0
    var tail = 0.0
    var cue = 0.0
    var curve: MixCurve = .equalPower
    var matchTempo = false
    var outgoingBPM = 120.0
    var incomingBPM = 120.0
    var effect: MixEffect? = nil

    var overlap: Double {
        automatic ? Self.defaultOverlap : (curve == .cut ? 0 : duration)
    }

    var envelope: MixCurve { automatic ? .equalPower : curve }
    var trimmedTail: Double { automatic ? 0 : tail }
    var cuePoint: Double { automatic ? 0 : cue }
    var tempoRate: Float {
        guard matchTempo, outgoingBPM > 0, incomingBPM > 0 else { return 1 }
        return Float(min(max(outgoingBPM / incomingBPM, 0.75), 1.33))
    }

    private static let defaultOverlap = 6.0
}

struct PlaylistMix: Codable, Identifiable {
    struct Entry: Codable, Identifiable {
        var id = UUID()
        let songKey: String
    }

    struct Pair: Codable, Hashable {
        let outgoing: UUID
        let incoming: UUID
    }

    var id = UUID()
    var name: String
    var entries: [Entry] = []
    var transitions: [Pair: MixTransition] = [:]
}

final class PlaylistMixStore: ObservableObject {
    @Published var playlists: [PlaylistMix] {
        didSet {
            if let data = try? JSONEncoder().encode(playlists) {
                defaults.set(data, forKey: key)
            }
        }
    }

    private let defaults: UserDefaults
    private let key = "muuzy.playlistMixes"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        playlists = defaults.data(forKey: key)
            .flatMap { try? JSONDecoder().decode([PlaylistMix].self, from: $0) } ?? []
    }
}
