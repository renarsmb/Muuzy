import AVFoundation
import Foundation

extension AVAudioUnitEQ {
    static func mixEqualizer() -> AVAudioUnitEQ {
        let equalizer = AVAudioUnitEQ(numberOfBands: 5)
        let bands: [(AVAudioUnitEQFilterType, Float)] = [
            (.highPass, 25), (.lowPass, 18_000), (.lowShelf, 165), (.parametric, 1_000), (.highShelf, 4_800)
        ]
        for (band, configuration) in zip(equalizer.bands, bands) {
            band.filterType = configuration.0
            band.frequency = configuration.1
            band.bandwidth = 1.1
            band.bypass = true
        }
        return equalizer
    }

    func applyMixTone(_ tone: MixTone) {
        for (band, frequency) in zip(bands.prefix(2), [tone.highPass, tone.lowPass]) {
            if let frequency { band.frequency = frequency }
            band.bypass = frequency == nil
        }
        for (band, gain) in zip(bands.dropFirst(2), [tone.bass, tone.mid, tone.treble]) {
            band.gain = min(max(gain, -24), 12)
            band.bypass = abs(gain) < 0.01
        }
    }
}

@MainActor
final class MixDeck {
    private let file: AVAudioFile
    private let node = AVAudioPlayerNode()
    private let speed = AVAudioUnitTimePitch()
    private let filter = AVAudioUnitEQ.mixEqualizer()
    private let soundEQ: AVAudioUnitEQ?
    private let engine: AVAudioEngine
    private var startFrame: AVAudioFramePosition = 0
    private var scheduled = false
    private var scheduleID = UUID()

    let duration: Double
    var onFinish: ((MixDeck) -> Void)?
    private(set) var isPlaying = false

    var rate: Float {
        get { speed.rate }
        set { speed.rate = newValue }
    }

    var volume: Float {
        get { node.volume }
        set { node.volume = newValue }
    }

    var currentTime: Double {
        get {
            var frame = startFrame
            if scheduled, let render = node.lastRenderTime,
               let playerTime = node.playerTime(forNodeTime: render) {
                frame += max(playerTime.sampleTime, 0)
            }
            return min(Double(frame) / file.processingFormat.sampleRate, duration)
        }
        set {
            let resume = isPlaying
            stop()
            startFrame = min(AVAudioFramePosition(max(newValue, 0) * file.processingFormat.sampleRate),
                             file.length)
            if resume { _ = play() }
        }
    }

    init(url: URL, engine: AVAudioEngine, soundFrequencies: [Float] = []) throws {
        file = try AVAudioFile(forReading: url)
        duration = Double(file.length) / file.processingFormat.sampleRate
        self.engine = engine

        soundEQ = soundFrequencies.isEmpty ? nil : AVAudioUnitEQ(numberOfBands: soundFrequencies.count)
        var units: [AVAudioNode] = [node, speed, filter]
        if let soundEQ {
            units.append(soundEQ)
            for (band, frequency) in zip(soundEQ.bands, soundFrequencies) {
                band.filterType = .parametric
                band.frequency = min(frequency, Float(file.processingFormat.sampleRate * 0.49))
                band.bandwidth = 1.15
                band.bypass = true
            }
        }
        for unit in units { engine.attach(unit) }
        let format = file.processingFormat
        engine.connect(node, to: speed, format: format)
        engine.connect(speed, to: filter, format: format)
        if let soundEQ {
            engine.connect(filter, to: soundEQ, format: format)
            engine.connect(soundEQ, to: engine.mainMixerNode, format: format)
        } else {
            engine.connect(filter, to: engine.mainMixerNode, format: format)
        }
    }

    func play() -> Bool {
        guard engine.isRunning else { return false }
        if !scheduled {
            let remaining = file.length - startFrame
            guard remaining > 0 else { return false }

            let id = scheduleID
            let frames = AVAudioFrameCount(clamping: remaining)
            node.scheduleSegment(file, startingFrame: startFrame, frameCount: frames, at: nil,
                                 completionCallbackType: .dataPlayedBack) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.scheduleID == id else { return }
                    let wasPlaying = self.isPlaying
                    self.isPlaying = false
                    self.scheduled = false
                    self.startFrame = self.file.length
                    if wasPlaying { self.onFinish?(self) }
                }
            }
            scheduled = true
        }
        node.play()
        isPlaying = true
        return true
    }

    func pause() {
        node.pause()
        isPlaying = false
    }

    func stop() {
        scheduleID = UUID()
        node.stop()
        scheduled = false
        isPlaying = false
    }

    func disconnect() {
        stop()
        engine.detach(node)
        engine.detach(speed)
        engine.detach(filter)
        if let soundEQ { engine.detach(soundEQ) }
    }

    func applyMixTone(_ tone: MixTone = MixTone()) {
        filter.applyMixTone(tone)
    }

    func applySoundEQ(_ gains: [Float], enabled: Bool) {
        guard let soundEQ else { return }
        soundEQ.bypass = !enabled || gains.allSatisfy { abs($0) < 0.01 }
        soundEQ.globalGain = -max(0, gains.max() ?? 0)
        for (band, gain) in zip(soundEQ.bands, gains) {
            band.gain = gain
            band.bypass = abs(gain) < 0.01
        }
    }
}
