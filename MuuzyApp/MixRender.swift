import AVFoundation
import Foundation

struct MixRender {
    private struct Clip {
        let url: URL
        let cue: Double
        let end: Double
        let rate: Float
        let frames: Int
    }

    private static let sampleRate = 44_100.0
    private static let block = 512

    static func render(urls: [URL], transitions: [MixTransition],
                       progress: (Double) -> Void) throws -> URL {
        guard !urls.isEmpty, transitions.count == urls.count - 1,
              urls.allSatisfy(\.isFileURL),
              let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2) else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        let clips = try urls.enumerated().map { index, url in
            let file = try AVAudioFile(forReading: url)
            let duration = Double(file.length) / file.processingFormat.sampleRate
            guard duration.isFinite, duration > 0 else { throw CocoaError(.fileReadCorruptFile) }
            let incoming = index > 0 ? transitions[index - 1] : nil
            let cue = incoming?.incomingStart(in: duration) ?? 0
            let rate = incoming?.tempoRate ?? 1
            let end = index < transitions.count ? transitions[index].outgoingEnd(in: duration, startingAt: cue) : duration
            let frames = max(1, Int(((end - cue) * sampleRate / Double(rate)).rounded()))
            return Clip(url: url, cue: cue, end: end, rate: rate, frames: frames)
        }
        var overlaps = [Int]()
        for index in transitions.indices {
            let available = max(0, clips[index].frames - (overlaps.last ?? 0))
            let seconds = transitions[index].overlapLength(outgoing: Double(available) / sampleRate,
                                                           incoming: Double(clips[index + 1].frames) / sampleRate)
            overlaps.append(Int(seconds * sampleRate))
        }

        let files = FileManager.default
        let scratch = files.temporaryDirectory.appending(component: "mix-\(UUID())", directoryHint: .isDirectory)
        try files.createDirectory(at: scratch, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: scratch) }
        let result = files.temporaryDirectory.appending(component: "\(UUID()).m4a")
        var complete = false
        defer { if !complete { try? files.removeItem(at: result) } }
        let total = clips.reduce(0) { $0 + 2 * $1.frames } - overlaps.reduce(0, +)
        var processed = 0
        var reported = -1
        func advance(_ frames: Int) {
            processed += frames
            let percent = min(100, Int(Double(processed) / Double(total) * 100))
            if percent != reported {
                reported = percent
                progress(Double(percent) / 100)
            }
        }

        func prepare(_ index: Int) throws -> URL {
            let url = scratch.appending(component: "\(index).caf")
            let leading = index > 0 ? overlaps[index - 1] : 0
            let trailing = index < overlaps.count ? overlaps[index] : 0
            let clip = clips[index]
            try renderClip(clip, to: url, format: format, advance: advance) { frame in
                if leading > 0, frame < leading {
                    return transitions[index - 1].automation(at: Double(frame) / Double(leading)).incomingTone
                }
                let fadeStart = clip.frames - trailing
                if trailing > 0, frame >= fadeStart {
                    return transitions[index].automation(at: Double(frame - fadeStart) / Double(trailing)).outgoingTone
                }
                return MixTone()
            }
            return url
        }

        func writeMix() throws {
            let output = try AVAudioFile(forWriting: result, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 192_000
            ], commonFormat: .pcmFormatFloat32, interleaved: false)
            guard let first = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(block)),
                  let second = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(block)),
                  let a = first.floatChannelData, let b = second.floatChannelData else {
                throw CocoaError(.fileWriteUnknown)
            }
            var currentURL = try prepare(0)
            var current = try AVAudioFile(forReading: currentURL)
            for index in clips.indices {
                let overlap = index < overlaps.count ? overlaps[index] : 0
                let soloEnd = clips[index].frames - overlap
                while Int(current.framePosition) < soloEnd {
                    try Task.checkCancellation()
                    let frames = min(block, soloEnd - Int(current.framePosition))
                    try read(current, into: first, count: frames)
                    try output.write(from: first)
                    advance(frames)
                }
                guard index < transitions.count else { break }
                let nextURL = try prepare(index + 1)
                let next = try AVAudioFile(forReading: nextURL)
                let settings = transitions[index]
                var elapsed = 0
                while elapsed < overlap {
                    try Task.checkCancellation()
                    let frames = min(block, overlap - elapsed)
                    try read(current, into: first, count: frames)
                    try read(next, into: second, count: frames)
                    let initial = settings.automation(at: Double(elapsed) / Double(overlap))
                    let final = settings.automation(at: Double(elapsed + frames) / Double(overlap))
                    for frame in 0..<frames {
                        let f = Float(frame) / Float(frames)
                        let gainA = initial.outgoingGain + f * (final.outgoingGain - initial.outgoingGain)
                        let gainB = initial.incomingGain + f * (final.incomingGain - initial.incomingGain)
                        for channel in 0..<2 {
                            a[channel][frame] = min(max(a[channel][frame] * gainA + b[channel][frame] * gainB, -1), 1)
                        }
                    }
                    try output.write(from: first)
                    advance(frames)
                    elapsed += frames
                }
                let oldURL = currentURL
                current = next
                currentURL = nextURL
                try files.removeItem(at: oldURL)
            }
        }
        try writeMix()
        complete = true
        return result
    }

    private static func read(_ file: AVAudioFile, into buffer: AVAudioPCMBuffer, count: Int) throws {
        try file.read(into: buffer, frameCount: AVAudioFrameCount(count))
        guard buffer.frameLength == AVAudioFrameCount(count) else { throw CocoaError(.fileReadCorruptFile) }
    }

    private static func renderClip(_ clip: Clip, to url: URL, format: AVAudioFormat,
                                   advance: (Int) -> Void, tone: (Int) -> MixTone) throws {
        let source = try AVAudioFile(forReading: clip.url)
        let input = source.processingFormat
        let start = AVAudioFramePosition((clip.cue * input.sampleRate).rounded(.down))
        let end = min(source.length, AVAudioFramePosition((clip.end * input.sampleRate).rounded()))
        guard end > start else { throw CocoaError(.fileReadCorruptFile) }
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let pitch = AVAudioUnitTimePitch()
        pitch.rate = clip.rate
        let eq = AVAudioUnitEQ.mixEqualizer()
        for engineNode in [player as AVAudioNode, pitch, eq] { engine.attach(engineNode) }
        engine.connect(player, to: pitch, format: input)
        engine.connect(pitch, to: eq, format: input)
        engine.connect(eq, to: engine.mainMixerNode, format: input)
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: AVAudioFrameCount(block))
        let writer = try AVAudioFile(forWriting: url, settings: format.settings,
                                     commonFormat: .pcmFormatFloat32, interleaved: false)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(block)) else {
            throw CocoaError(.fileWriteUnknown)
        }
        player.scheduleSegment(source, startingFrame: start, frameCount: AVAudioFrameCount(clamping: end - start),
                               at: nil, completionHandler: nil)
        try engine.start()
        defer { player.stop(); engine.stop() }
        player.play()
        var written = 0
        var stalls = 0
        while written < clip.frames {
            try Task.checkCancellation()
            let frames = min(block, clip.frames - written)
            eq.applyMixTone(tone(written + frames / 2))
            let status = try engine.renderOffline(AVAudioFrameCount(frames), to: buffer)
            if status == .success, buffer.frameLength > 0 {
                try writer.write(from: buffer)
                let count = Int(buffer.frameLength)
                written += count
                advance(count)
                stalls = 0
            } else {
                stalls += 1
                if status == .error || stalls >= 12 { throw CocoaError(.fileWriteUnknown) }
            }
        }
    }
}
