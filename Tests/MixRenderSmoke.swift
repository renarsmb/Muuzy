import AVFoundation
import Foundation

@main struct MixRenderSmoke {
    static func main() throws {
        let files = FileManager.default
        let base = files.temporaryDirectory.appending(component: "muuzy-mix-test-\(UUID())")
        try files.createDirectory(at: base, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: base) }
        let first = base.appending(component: "first.caf")
        let second = base.appending(component: "second.caf")
        try tone(at: first, sampleRate: 44_100, channels: 2, frequency: 250)
        try tone(at: second, sampleRate: 48_000, channels: 1, frequency: 800)
        let originalSources = try [first, second].map { try Data(contentsOf: $0) }

        var transition = MixTransition(automatic: false, duration: 1, tail: 0.4, cue: 0.5,
                                       curve: .linear, matchTempo: true, outgoingBPM: 110, incomingBPM: 100,
                                       effect: .lowPass)
        transition.outgoing = MixChannel(gain: -3, bass: -3)
        var lastProgress = 0.0
        let mixed = try MixRender.render(urls: [first, second], transitions: [transition]) {
            precondition($0 >= lastProgress)
            lastProgress = $0
        }
        defer { try? files.removeItem(at: mixed) }
        let audio = try AVAudioFile(forReading: mixed)
        let duration = Double(audio.length) / audio.processingFormat.sampleRate
        let expected = 3 - 0.4 + (3 - 0.5) / 1.1 - 1
        precondition(abs(duration - expected) < 0.12, "Expected \(expected) seconds, found \(duration)")
        precondition(lastProgress == 1)
        let format = audio.processingFormat
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4_096)!
        for seconds in [0.5, 2.0, 3.2] {
            audio.framePosition = Int64(seconds * format.sampleRate)
            try audio.read(into: buffer)
            let samples = buffer.floatChannelData![0]
            let energy = (0..<Int(buffer.frameLength)).map { samples[$0] * samples[$0] }.reduce(0, +)
            precondition(energy > 0.01, "Audio was missing near \(seconds) s")
        }
        let sources = try [first, second].map { try Data(contentsOf: $0) }
        precondition(sources == originalSources, "The renderer changed a source file")
        let saved = try JSONDecoder().decode(MixTransition.self, from: JSONEncoder().encode(transition))
        precondition(saved == transition)
        print("Rendered non-destructive tempo-matched trim and overlap with a low-pass filter.")
    }

    private static func tone(at url: URL, sampleRate: Double, channels: AVAudioChannelCount, frequency: Double) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: channels)!
        let file = try AVAudioFile(forWriting: url, settings: format.settings,
                                   commonFormat: .pcmFormatFloat32, interleaved: false)
        let count = AVAudioFrameCount(sampleRate * 3)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count)!
        buffer.frameLength = count
        for channel in 0..<Int(channels) {
            for frame in 0..<Int(count) {
                buffer.floatChannelData![channel][frame] = Float(0.35 * sin(2 * .pi * frequency * Double(frame) / sampleRate))
            }
        }
        try file.write(from: buffer)
    }
}
