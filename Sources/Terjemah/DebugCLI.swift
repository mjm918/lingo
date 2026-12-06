import AppKit
import AVFoundation

/// Command-line test mode, for checking each part without the menu bar UI:
///   Lingo --transcribe <audio file>
///   Lingo --ocr <image file>
///   Lingo --translate "<text>"
///   Lingo --stream <audio file> [speakers]   (live: ElevenLabs + Claude, in real time)
enum DebugCLI {
    static func runIfRequested() {
        let args = CommandLine.arguments
        guard args.count >= 3, ["--transcribe", "--ocr", "--translate", "--stream", "--probe"].contains(args[1]) else { return }
        Task {
            do {
                switch args[1] {
                case "--transcribe": try await transcribe(path: args[2])
                case "--ocr": try ocr(path: args[2])
                case "--stream": try await stream(path: args[2])
                case "--probe": try await probe(path: args[2], query: Array(args.dropFirst(3)))
                default: try await translate(args[2...].joined(separator: " "))
                }
                exit(0)
            } catch {
                print("Error: \(error.localizedDescription)")
                exit(1)
            }
        }
        RunLoop.main.run()
    }

    private static func loadMono16k(path: String) throws -> [Float] {
        let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
        let format = file.processingFormat
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length)) else { return [] }
        try file.read(into: buffer)
        let frames = Int(buffer.frameLength)
        let channels = Int(format.channelCount)
        var mono = [Float](repeating: 0, count: frames)
        for c in 0 ..< channels {
            let data = buffer.floatChannelData![c]
            for i in 0 ..< frames { mono[i] += data[i] / Float(channels) }
        }
        return Resampler.resample(mono, from: format.sampleRate, to: 16000)
    }

    /// Streams a file through the same pipeline as live subtitles and conversations,
    /// at normal speed, and translates each sentence.
    @MainActor
    private static func stream(path: String) async throws {
        guard let key = ProcessInfo.processInfo.environment["ELEVENLABS_API_KEY"] ?? Keychain.elevenLabsKey else {
            print("No ElevenLabs key. Add it in Settings, or set ELEVENLABS_API_KEY."); return
        }
        let samples = try loadMono16k(path: path) + [Float](repeating: 0, count: 16000 * 4)
        let start = Date()
        @Sendable func stamp() -> String { String(format: "%5.1fs", Date().timeIntervalSince(start)) }
        let channel = TranscriptionChannel(options: RealtimeOptions(speakerLabels: CommandLine.arguments.contains("speakers")))
        channel.onStatus = { status in if status == .live { print("\(stamp())  connected") } }
        channel.onFatal = { message in print("\(stamp())  error: \(message)"); exit(1) }
        channel.onSegment = { segment in
            let speakers = segment.turns.map { "\($0.speaker ?? "?"): \($0.text)" }.joined(separator: " | ")
            print("\(stamp())  ✓ [\(segment.language ?? "?")] \(segment.text)" + (speakers.isEmpty ? "" : "\n          speakers: \(speakers)"))
            guard !segment.isEnglish, Keychain.claudeKey != nil else { return }
            let sent = Date()
            Task {
                do {
                    let result = try await ClaudeTranslator.shared.translate(segment.text, kind: .speech, model: Preferences.liveModel)
                    print("\(stamp())  → \(result.translation)  (\(result.sourceLanguage), Claude took \(String(format: "%.1f", Date().timeIntervalSince(sent))) s)")
                } catch {
                    print("\(stamp())  → translation failed: \(error.localizedDescription)")
                }
            }
        }
        channel.start(apiKey: key)
        var index = 0
        while index < samples.count {
            channel.buffer.append(Array(samples[index ..< min(index + 4000, samples.count)]), rate: 16000)
            index += 4000
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        try await Task.sleep(nanoseconds: 4_000_000_000)
        channel.stop()
    }

    /// Prints ElevenLabs' raw messages for a file, with extra query options like diarize=true.
    private static func probe(path: String, query: [String]) async throws {
        guard let key = Keychain.elevenLabsKey else { print("No ElevenLabs key"); return }
        var components = URLComponents(string: "wss://api.elevenlabs.io/v1/speech-to-text/realtime")!
        components.queryItems = [URLQueryItem(name: "audio_format", value: "pcm_16000")] + query.map {
            let parts = $0.split(separator: "=", maxSplits: 1).map(String.init)
            return URLQueryItem(name: parts[0], value: parts.count > 1 ? parts[1] : "true")
        }
        var request = URLRequest(url: components.url!)
        request.setValue(key, forHTTPHeaderField: "xi-api-key")
        let task = URLSession.shared.webSocketTask(with: request)
        task.resume()
        let start = Date()
        @Sendable func listen() {
            task.receive { result in
                guard case let .success(.string(text)) = result else {
                    if case let .failure(error) = result { print("closed: \(error.localizedDescription)") }
                    return
                }
                if !text.contains("\"partial_transcript\"") || text.contains("\"language_code\":\"") {
                    print(String(format: "%5.1fs ", Date().timeIntervalSince(start)) + String(text.prefix(700)))
                }
                listen()
            }
        }
        listen()
        let samples = try loadMono16k(path: path) + [Float](repeating: 0, count: 16000 * 3)
        var index = 0
        while index < samples.count {
            let part = Array(samples[index ..< min(index + 4000, samples.count)])
            let message: [String: Any] = ["message_type": "input_audio_chunk", "audio_base_64": ElevenLabsRealtime.pcm16(part).base64EncodedString(), "commit": false, "sample_rate": 16000]
            let data = try JSONSerialization.data(withJSONObject: message)
            try await task.send(.string(String(data: data, encoding: .utf8)!))
            index += 4000
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        try await Task.sleep(nanoseconds: 4_000_000_000)
        task.cancel(with: .normalClosure, reason: nil)
    }

    private static func transcribe(path: String) async throws {
        let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
        let format = file.processingFormat
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length)) else { return }
        try file.read(into: buffer)
        let frames = Int(buffer.frameLength)
        let channels = Int(format.channelCount)
        var mono = [Float](repeating: 0, count: frames)
        for c in 0 ..< channels {
            let data = buffer.floatChannelData![c]
            for i in 0 ..< frames { mono[i] += data[i] / Float(channels) }
        }
        let samples = Resampler.resample(mono, from: format.sampleRate, to: AppAudioRecorder.sampleRate)
        guard let key = ProcessInfo.processInfo.environment["ELEVENLABS_API_KEY"] ?? Keychain.elevenLabsKey else {
            print("No ElevenLabs key"); return
        }
        print("Audio: \(String(format: "%.1f", Double(samples.count) / AppAudioRecorder.sampleRate)) s")
        let start = Date()
        let result = try await SpeechTranscriber.transcribe(samples, apiKey: key)
        print("Language: \(result.language)  (took \(String(format: "%.1f", Date().timeIntervalSince(start))) s)")
        print("Text: \(result.text)")
    }

    private static func ocr(path: String) throws {
        guard let image = NSImage(contentsOfFile: path)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            print("Could not open image"); return
        }
        print(try ScreenTextReader.recognizeText(in: image))
    }

    private static func translate(_ text: String) async throws {
        let result = try await ClaudeTranslator.shared.translate(text, kind: .text)
        print("[\(result.sourceLanguage)] \(result.translation)")
    }
}
