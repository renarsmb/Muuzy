import AVFoundation
import Foundation

struct MixAnalysis: Sendable {
    let duration: Double
    let waveform: [Float]
    let bpm: Double?
    let key: String?

    static func read(_ url: URL) throws -> MixAnalysis {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let sampleRate = format.sampleRate
        let length = file.length
        let bins = 96
        guard length > 0, sampleRate > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8_192) else {
            return MixAnalysis(duration: 0, waveform: [], bpm: nil, key: nil)
        }

        let tempoFrames = min(length, AVAudioFramePosition(sampleRate * 60))
        let hop = max(Int(sampleRate / 100), 1)
        var peaks = [Float](repeating: 0, count: bins)
        var energy = [Double](repeating: 0, count: Int(tempoFrames) / hop + 1)
        var chroma = [Double](repeating: 0, count: 12)
        var frame: AVAudioFramePosition = 0
        while frame < length {
            try Task.checkCancellation()
            try file.read(into: buffer)
            guard buffer.frameLength > 0, let channels = buffer.floatChannelData else { break }
            let channelCount = Int(format.channelCount)
            if frame < tempoFrames, frame / 8_192 % 5 == 0 {
                accumulateChroma(channel: channels[0], frames: Int(buffer.frameLength),
                                 sampleRate: sampleRate, in: &chroma)
            }
            for i in stride(from: 0, to: Int(buffer.frameLength), by: 4) {
                let position = frame + AVAudioFramePosition(i)
                let bin = min(Int(position * AVAudioFramePosition(bins) / length), bins - 1)
                var level: Float = 0
                for channel in 0..<channelCount {
                    level = max(level, abs(channels[channel][i]))
                }
                peaks[bin] = max(peaks[bin], level)
                if position < tempoFrames {
                    energy[Int(position) / hop] += Double(level * level)
                }
            }
            frame += AVAudioFramePosition(buffer.frameLength)
        }
        let peak = max(peaks.max() ?? 0, 0.01)
        return MixAnalysis(duration: Double(length) / sampleRate, waveform: peaks.map { $0 / peak },
                           bpm: estimateBPM(energy, ticksPerSecond: sampleRate / Double(hop)),
                           key: estimateKey(chroma))
    }

    private static func accumulateChroma(channel: UnsafePointer<Float>, frames: Int, sampleRate: Double,
                                         in chroma: inout [Double]) {
        guard frames >= 4_096 else { return }
        let samples = stride(from: 0, to: frames, by: 4).map { frame in
            let window = 0.5 - 0.5 * cos(2 * .pi * Double(frame) / Double(frames - 1))
            return Double(channel[frame]) * window
        }
        let handledRate = sampleRate / 4
        for note in 45...83 {
            let frequency = 440 * pow(2, Double(note - 69) / 12)
            guard frequency < handledRate / 2 else { break }
            let coefficient = 2 * cos(2 * .pi * frequency / handledRate)
            var previous = 0.0
            var older = 0.0
            for sample in samples {
                let current = sample + coefficient * previous - older
                older = previous
                previous = current
            }
            let power = max(previous * previous + older * older - coefficient * previous * older, 0)
            chroma[note % 12] += sqrt(power)
        }
    }

    private static func estimateKey(_ chroma: [Double]) -> String? {
        let mean = chroma.reduce(0, +) / 12
        guard mean > 0 else { return nil }
        let names = ["C", "C♯", "D", "E♭", "E", "F", "F♯", "G", "A♭", "A", "B♭", "B"]
        let major = [6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88]
        let minor = [6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17]
        var best = (score: 0.0, name: "")
        for (profile, mode) in [(major, "major"), (minor, "minor")] {
            let profileMean = profile.reduce(0, +) / 12
            let weight = sqrt(profile.reduce(0) { $0 + pow($1 - profileMean, 2) })
            for root in names.indices {
                let score = profile.indices.reduce(0.0) { score, note in
                    score + (chroma[(root + note) % 12] - mean) * (profile[note] - profileMean)
                } / weight
                if score > best.score { best = (score, "\(names[root]) \(mode)") }
            }
        }
        return best.name.isEmpty ? nil : best.name
    }

    private static func estimateBPM(_ energy: [Double], ticksPerSecond: Double) -> Double? {
        guard energy.count > Int(ticksPerSecond * 5) else { return nil }
        let envelope = energy.map { log1p($0) }
        let onsets = zip(envelope.dropFirst(), envelope).map { max($0.0 - $0.1, 0) }
        let totalEnergy = onsets.reduce(0) { $0 + $1 * $1 }
        guard totalEnergy > 0 else { return nil }

        let minLag = Int(ticksPerSecond * 60 / 180)
        let maxLag = Int(ticksPerSecond * 60 / 65)
        var strongest = 0.0
        var bestLag = 0
        for lag in minLag...maxLag {
            let score = zip(onsets.dropFirst(lag), onsets).reduce(0.0) { $0 + $1.0 * $1.1 }
            if score > strongest {
                strongest = score
                bestLag = lag
            }
        }
        guard bestLag > 0, strongest / totalEnergy >= 0.18 else { return nil }
        return (ticksPerSecond * 60 / Double(bestLag)).rounded()
    }
}
