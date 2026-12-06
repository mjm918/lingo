import AVFoundation

enum MicError: LocalizedError {
    case noMicrophone

    var errorDescription: String? {
        switch self {
        case .noMicrophone: return "No microphone was found."
        }
    }
}

/// Records the Mac's microphone (or the headset mic) as mono floats.
final class MicRecorder: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private var observer: NSObjectProtocol?
    private var running = false

    /// Called on an audio thread with each chunk of mono audio and its sample rate.
    var onSamples: (@Sendable ([Float], Double) -> Void)?
    /// Called on an audio thread with a 0...1 loudness value.
    var onLevel: (@Sendable (Float) -> Void)?

    func start() throws {
        guard !running else { return }
        try startEngine()
        running = true
        // Plugging in or removing a headset changes the input; start again on the new one.
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            guard let self, self.running else { return }
            self.engine.inputNode.removeTap(onBus: 0)
            try? self.startEngine()
        }
    }

    func stop() {
        guard running else { return }
        running = false
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }

    private func startEngine() throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw MicError.noMicrophone }
        let rate = format.sampleRate
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
            guard let self, let channels = buffer.floatChannelData else { return }
            let frames = Int(buffer.frameLength)
            let count = Int(buffer.format.channelCount)
            guard frames > 0 else { return }
            var mono = [Float](repeating: 0, count: frames)
            for c in 0 ..< count {
                let data = channels[c]
                for i in 0 ..< frames { mono[i] += data[i] }
            }
            if count > 1 {
                let scale = 1 / Float(count)
                for i in 0 ..< frames { mono[i] *= scale }
            }
            var sum: Float = 0
            for value in mono { sum += value * value }
            let rms = (sum / Float(frames)).squareRoot()
            self.onSamples?(mono, rate)
            self.onLevel?(min(1, rms * 12))
        }
        engine.prepare()
        try engine.start()
    }
}
