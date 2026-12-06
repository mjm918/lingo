import AppKit
import AVFoundation
import ScreenCaptureKit

enum RecorderError: LocalizedError {
    case noDisplay

    var errorDescription: String? {
        switch self {
        case .noDisplay: return "No screen was found to record from."
        }
    }
}

/// Records the sound one app is playing (or all sound) with ScreenCaptureKit.
/// Audio arrives as 16 kHz mono floats, the format Whisper expects.
final class AppAudioRecorder: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    static let sampleRate: Double = 16000

    private var stream: SCStream?
    private let queue = DispatchQueue(label: "app.terjemah.audio")
    private let lock = NSLock()
    private var samples: [Float] = []
    private var sourceRate: Double = AppAudioRecorder.sampleRate

    /// Called on a background queue with a 0...1 loudness value.
    var onLevel: (@Sendable (Float) -> Void)?
    /// Called on a background queue with each new chunk of mono audio and its sample rate.
    var onSamples: (@Sendable ([Float], Double) -> Void)?
    /// Set to false when only `onSamples` is needed (live subtitles), so memory doesn't grow.
    var keepsSamples = true
    /// Called if macOS stops the recording by itself.
    var onUnexpectedStop: (@Sendable (Error) -> Void)?

    /// Starts recording. Returns a label for what is being recorded, like "WhatsApp".
    func start(app: NSRunningApplication?, allSound: Bool) async throws -> String {
        lock.withLock {
            samples.removeAll(keepingCapacity: true)
            sourceRate = Self.sampleRate
        }

        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let display = content.displays.first else { throw RecorderError.noDisplay }
        let me = getpid()
        let everyoneButMe = SCContentFilter(
            display: display,
            excludingApplications: content.applications.filter { $0.processID == me },
            exceptingWindows: []
        )

        var filter = everyoneButMe
        var label = "all sound"
        if !allSound, let app, app.processIdentifier != me, let bundleID = app.bundleIdentifier {
            // Include the app's helper processes too: browsers and Electron apps play sound from helpers.
            let matches = content.applications.filter { candidate in
                let id = candidate.bundleIdentifier
                if candidate.processID == app.processIdentifier || id == bundleID || id.hasPrefix(bundleID + ".") {
                    return true
                }
                return bundleID == "com.apple.Safari" && id.hasPrefix("com.apple.WebKit")
            }
            if !matches.isEmpty {
                filter = SCContentFilter(display: display, including: matches, exceptingWindows: [])
                label = app.localizedName ?? bundleID
            }
        }

        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = Int(Self.sampleRate)
        config.channelCount = 1
        // Video is not used; keep it tiny and slow.
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 1)

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try await stream.startCapture()
        self.stream = stream
        return label
    }

    /// Stops recording and returns the audio as 16 kHz mono samples.
    func stop() async -> [Float] {
        if let stream {
            try? await stream.stopCapture()
        }
        stream = nil
        let (recorded, rate) = lock.withLock { (samples, sourceRate) }
        if abs(rate - Self.sampleRate) < 1 { return recorded }
        return Resampler.resample(recorded, from: rate, to: Self.sampleRate)
    }

    // MARK: SCStreamOutput

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, sampleBuffer.isValid,
              let format = sampleBuffer.formatDescription,
              let asbdPointer = CMAudioFormatDescriptionGetStreamBasicDescription(format) else { return }
        let asbd = asbdPointer.pointee
        let isFloat = asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0
        let nonInterleaved = asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
        let channels = Int(asbd.mChannelsPerFrame)
        guard isFloat, asbd.mBitsPerChannel == 32, channels > 0 else { return }

        var mono: [Float] = []
        do {
            try sampleBuffer.withAudioBufferList { list, _ in
                guard list.count > 0 else { return }
                if nonInterleaved {
                    let frames = Int(list[0].mDataByteSize) / MemoryLayout<Float>.size
                    mono = [Float](repeating: 0, count: frames)
                    for buffer in list {
                        guard let data = buffer.mData else { continue }
                        let pointer = data.assumingMemoryBound(to: Float.self)
                        for i in 0 ..< frames { mono[i] += pointer[i] }
                    }
                    if list.count > 1 {
                        let scale = 1 / Float(list.count)
                        for i in 0 ..< frames { mono[i] *= scale }
                    }
                } else {
                    guard let data = list[0].mData else { return }
                    let total = Int(list[0].mDataByteSize) / MemoryLayout<Float>.size
                    let frames = total / channels
                    let pointer = data.assumingMemoryBound(to: Float.self)
                    mono = (0 ..< frames).map { frame in
                        var sum: Float = 0
                        for channel in 0 ..< channels { sum += pointer[frame * channels + channel] }
                        return sum / Float(channels)
                    }
                }
            }
        } catch {
            return
        }
        guard !mono.isEmpty else { return }

        var sumOfSquares: Float = 0
        for value in mono { sumOfSquares += value * value }
        let rms = sqrt(sumOfSquares / Float(mono.count))
        let keep = keepsSamples
        lock.withLock {
            if keep { samples.append(contentsOf: mono) }
            sourceRate = asbd.mSampleRate
        }
        onSamples?(mono, asbd.mSampleRate)
        onLevel?(Self.level(fromRMS: rms))
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onUnexpectedStop?(error)
    }

    /// Maps loudness to 0...1 on a decibel scale (-50 dB is silent, 0 dB is full).
    private static func level(fromRMS rms: Float) -> Float {
        guard rms > 0 else { return 0 }
        let db = 20 * log10(rms)
        return max(0, min(1, (db + 50) / 50))
    }
}

enum Resampler {
    static func resample(_ input: [Float], from sourceRate: Double, to targetRate: Double) -> [Float] {
        guard !input.isEmpty,
              let inFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sourceRate, channels: 1, interleaved: false),
              let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: targetRate, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: inFormat, to: outFormat),
              let inBuffer = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: AVAudioFrameCount(input.count))
        else { return input }

        inBuffer.frameLength = AVAudioFrameCount(input.count)
        input.withUnsafeBufferPointer { source in
            inBuffer.floatChannelData![0].update(from: source.baseAddress!, count: input.count)
        }
        let capacity = AVAudioFrameCount(Double(input.count) * targetRate / sourceRate) + 1024
        guard let outBuffer = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: capacity) else { return input }

        var delivered = false
        var error: NSError?
        converter.convert(to: outBuffer, error: &error) { _, status in
            if delivered {
                status.pointee = .endOfStream
                return nil
            }
            delivered = true
            status.pointee = .haveData
            return inBuffer
        }
        guard error == nil, let channel = outBuffer.floatChannelData?[0] else { return input }
        return Array(UnsafeBufferPointer(start: channel, count: Int(outBuffer.frameLength)))
    }
}
