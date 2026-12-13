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
    case lowPass = "Low-pass sweep"

    var id: Self { self }

}

enum MixPreset: String, CaseIterable, Identifiable {
    case auto = "Auto", blend = "Blend", fade = "Fade", rise = "Rise", bassSwap = "Bass Swap", dip = "Dip", cut = "Cut"

    var id: Self { self }

    func apply(to transition: inout MixTransition) {
        transition.automatic = self == .auto
        transition.effect = switch self {
        case .rise: .filterRise
        case .bassSwap: .bassSwap
        default: MixEffect.none
        }
        transition.curve = switch self {
        case .fade: .linear
        case .dip: .fadeThrough
        case .cut: .cut
        default: .equalPower
        }
        transition.duration = self == .rise ? 8 : 6
        transition.outgoing = nil
        transition.incoming = nil
    }
}

struct MixChannel: Codable, Equatable {
    var gain = 0.0
    var bass = 0.0
    var mid = 0.0
    var treble = 0.0
}

struct MixTone {
    var bass: Float = 0
    var mid: Float = 0
    var treble: Float = 0
    var highPass: Float? = nil
    var lowPass: Float? = nil
}

struct MixAutomation {
    let outgoingGain: Float
    let incomingGain: Float
    let outgoingTone: MixTone
    let incomingTone: MixTone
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
    var outgoing: MixChannel? = nil
    var incoming: MixChannel? = nil
    var effectStrength: Double? = nil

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

    func incomingStart(in length: Double) -> Double {
        min(max(cuePoint, 0), max(length - 0.25, 0))
    }

    func outgoingEnd(in length: Double, startingAt start: Double = 0) -> Double {
        length - min(max(trimmedTail, 0), max(length - start - 0.25, 0))
    }

    func overlapLength(outgoing: Double, incoming: Double) -> Double {
        let seconds = max(0, min(overlap, outgoing * 0.7, incoming * 0.7))
        return seconds >= 0.08 ? seconds : 0
    }

    func automation(at progress: Double) -> MixAutomation {
        let p = min(max(progress, 0), 1)
        let volumes = envelope.volumes(at: p)
        let first = automatic ? MixChannel() : (outgoing ?? MixChannel())
        let second = automatic ? MixChannel() : (incoming ?? MixChannel())
        func tone(_ channel: MixChannel, amount: Double) -> MixTone {
            MixTone(bass: Float(channel.bass * amount), mid: Float(channel.mid * amount),
                    treble: Float(channel.treble * amount))
        }
        var a = tone(first, amount: p)
        var b = tone(second, amount: 1 - p)
        let strength = Float(min(max(effectStrength ?? 1, 0), 1))
        let t = Float(p)
        if !automatic && strength > 0 {
            switch effect ?? .none {
            case .none: break
            case .bassSwap:
                a.bass -= 14 * min(t * 2, 1) * strength
                b.bass -= 14 * min((1 - t) * 2, 1) * strength
            case .filterRise:
                a.highPass = 25 + 1_400 * t * t * strength
                b.highPass = 25 + 1_100 * (1 - t) * (1 - t) * strength
            case .lowPass:
                a.lowPass = 18_000 * pow(Float(0.035), t * strength)
                b.lowPass = 18_000 * pow(Float(0.035), (1 - t) * strength)
            }
        }
        return MixAutomation(outgoingGain: volumes.outgoing * Float(pow(10, first.gain * p / 20)),
                             incomingGain: volumes.incoming * Float(pow(10, second.gain * (1 - p) / 20)),
                             outgoingTone: a, incomingTone: b)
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
    var coverID: UUID?
    var entries: [Entry] = []
    var transitions: [Pair: MixTransition] = [:]

    func editableCopy() -> Self {
        Self(name: "\(name) Copy", coverID: coverID, entries: entries, transitions: transitions)
    }
}

final class PlaylistMixStore: ObservableObject {
    @MainActor static let shared = PlaylistMixStore()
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

    func coverURL(_ id: UUID?) -> URL? {
        id.map(coverFileURL)
    }

    private func coverFileURL(_ id: UUID) -> URL {
        return URL.applicationSupportDirectory.appending(component: "PlaylistCovers", directoryHint: .isDirectory)
            .appending(component: "\(id.uuidString).jpg")
    }

    func saveCover(_ data: Data) throws -> UUID {
        let id = UUID()
        let url = coverFileURL(id)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        return id
    }

    func removeUnusedCover(_ id: UUID?) {
        guard let id, !playlists.contains(where: { $0.coverID == id }) else { return }
        try? FileManager.default.removeItem(at: coverFileURL(id))
    }
}
