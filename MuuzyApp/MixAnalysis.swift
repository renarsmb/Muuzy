import AVFoundation
import Foundation

struct MixAnalysis: Sendable {
    let duration: Double
    let waveform: [Float]
    let bpm: Double?

    static func read(_ url: URL) throws -> MixAnalysis {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let sampleRate = format.sampleRate
        let length = file.length
        let bins = 96
        guard length > 0, sampleRate > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8_192) else {
            return MixAnalysis(duration: 0, waveform: [], bpm: nil)
        }

        let tempoFrames = min(length, AVAudioFramePosition(sampleRate * 60))
        let hop = max(Int(sampleRate / 100), 1)
        var peaks = [Float](repeating: 0, count: bins)
        var energy = [Double](repeating: 0, count: Int(tempoFrames) / hop + 1)
        var frame: AVAudioFramePosition = 0
        while frame < length {
            try Task.checkCancellation()
            try file.read(into: buffer)
            guard buffer.frameLength > 0, let channels = buffer.floatChannelData else { break }
            let channelCount = Int(format.channelCount)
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
                           bpm: estimateBPM(energy, ticksPerSecond: sampleRate / Double(hop)))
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
