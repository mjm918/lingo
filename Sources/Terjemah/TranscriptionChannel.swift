import Foundation

/// One live audio feed going to ElevenLabs: buffers audio, sends it four times a second,
/// keeps the connection alive during silence, and reconnects if it drops.
@MainActor
final class TranscriptionChannel {
    enum Status {
        case connecting, live, reconnecting
    }

    let buffer = AudioChunkBuffer()
    var onPartial: ((String) -> Void)?
    var onSegment: ((RealtimeSegment) -> Void)?
    var onStatus: ((Status) -> Void)?
    /// Something that can't be fixed by reconnecting, like a bad key or no quota left.
    var onFatal: ((String) -> Void)?

    private let options: RealtimeOptions
    private var socket: ElevenLabsRealtime?
    private var timer: Timer?
    private var apiKey = ""
    private var reconnects = 0
    private var lastSend = Date()
    private var running = false
    // People pause mid-sentence. Pieces without an ending (. ? !) are held briefly and
    // joined to the next piece, so Claude translates whole sentences, not fragments.
    private var held: RealtimeSegment?
    private var quietTimer: Task<Void, Never>?
    private var maxTimer: Task<Void, Never>?

    init(options: RealtimeOptions = RealtimeOptions()) {
        self.options = options
    }

    func start(apiKey: String) {
        self.apiKey = apiKey
        running = true
        reconnects = 0
        buffer.reset()
        connect()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.flush() }
        }
    }

    func stop() {
        running = false
        quietTimer?.cancel()
        maxTimer?.cancel()
        held = nil
        timer?.invalidate()
        timer = nil
        socket?.close()
        socket = nil
    }

    private func connect() {
        socket?.close()
        let socket = ElevenLabsRealtime(options: options) { [weak self] event in
            Task { @MainActor in self?.handle(event) }
        }
        self.socket = socket
        lastSend = Date()
        onStatus?(reconnects == 0 ? .connecting : .reconnecting)
        socket.connect(apiKey: apiKey)
    }

    private func handle(_ event: RealtimeEvent) {
        guard running else { return }
        switch event {
        case .started:
            reconnects = 0
            onStatus?(.live)
        case let .partial(text):
            // New words while a piece is held: the sentence goes on, so keep holding.
            if held != nil, !text.isEmpty { quietTimer?.cancel() }
            let start = held?.text ?? ""
            onPartial?([start, text].filter { !$0.isEmpty }.joined(separator: " "))
        case let .segment(segment):
            receive(segment)
        case let .failed(kind, message):
            switch kind {
            case "auth_error":
                fatal("ElevenLabs did not accept the API key. Check it in Settings.")
            case "quota_exceeded":
                fatal("Your ElevenLabs quota is used up.")
            case "unaccepted_terms":
                fatal("Accept the ElevenLabs terms in your ElevenLabs account first.")
            case "session_time_limit_exceeded", "insufficient_audio_activity", "rate_limited",
                 "queue_overflow", "resource_exhausted", "transcriber_error":
                reconnect(reason: message)
            default:
                fatal("ElevenLabs: \(message)")
            }
        case let .closed(reason):
            reconnect(reason: reason ?? "connection closed")
        }
    }

    private func receive(_ segment: RealtimeSegment) {
        var current = segment
        if let previous = held {
            quietTimer?.cancel()
            maxTimer?.cancel()
            held = nil
            if Self.sameSpeaker(previous, segment) {
                current = Self.join(previous, segment)
            } else {
                onSegment?(previous)
            }
        }
        let words = current.text.split(separator: " ").count
        if Self.endsSentence(current.text) || words >= 40 {
            onPartial?("")
            onSegment?(current)
            return
        }
        held = current
        onPartial?(current.text)
        // Send it after a real pause (no new words for 1.2 s), and never later than 6 s.
        quietTimer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else { return }
            self?.releaseHeld()
        }
        maxTimer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard !Task.isCancelled else { return }
            self?.releaseHeld()
        }
    }

    private func releaseHeld() {
        quietTimer?.cancel()
        maxTimer?.cancel()
        guard let segment = held else { return }
        held = nil
        onPartial?("")
        onSegment?(segment)
    }

    private static func endsSentence(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: CharacterSet(charactersIn: " \"'”’)»"))
        guard let last = trimmed.last else { return true }
        return ".?!。？！…".contains(last)
    }

    private static func sameSpeaker(_ a: RealtimeSegment, _ b: RealtimeSegment) -> Bool {
        guard let left = a.turns.last?.speaker, let right = b.turns.first?.speaker else { return true }
        return left == right
    }

    private static func join(_ a: RealtimeSegment, _ b: RealtimeSegment) -> RealtimeSegment {
        var joined = RealtimeSegment(text: a.text + " " + b.text, language: b.language ?? a.language)
        if a.turns.isEmpty || b.turns.isEmpty {
            joined.turns = a.turns + b.turns
        } else {
            var turns = a.turns
            var rest = b.turns
            if turns[turns.count - 1].speaker == rest[0].speaker {
                turns[turns.count - 1].text += " " + rest.removeFirst().text
            }
            joined.turns = turns + rest
        }
        return joined
    }

    private func reconnect(reason: String) {
        guard running else { return }
        // Drop the old connection now, so its own "closed" message can't start a second reconnect.
        socket?.close()
        socket = nil
        reconnects += 1
        guard reconnects <= 4 else {
            fatal("Lost the connection to ElevenLabs (\(reason)).")
            return
        }
        onStatus?(.reconnecting)
        let delay = UInt64(reconnects) * 700_000_000
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: delay)
            guard let self, self.running, self.socket == nil else { return }
            self.connect()
        }
    }

    private func fatal(_ message: String) {
        stop()
        onFatal?(message)
    }

    /// Every quarter second, send what was recorded. During silence, send silence
    /// now and then, because ElevenLabs closes a connection that gets nothing for 15 seconds.
    private func flush() {
        guard let socket else { return }
        var samples = buffer.take()
        if samples.isEmpty {
            guard Date().timeIntervalSince(lastSend) > 2 else { return }
            samples = [Float](repeating: 0, count: ElevenLabsRealtime.sampleRate / 4)
        }
        socket.send(pcm: ElevenLabsRealtime.pcm16(samples))
        lastSend = Date()
    }
}

/// Collects audio from the recording thread until the next send.
final class AudioChunkBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []
    private var rate: Double = 16000

    func append(_ chunk: [Float], rate: Double) {
        lock.withLock {
            if abs(rate - self.rate) > 1 { samples.removeAll() }
            samples.append(contentsOf: chunk)
            self.rate = rate
        }
    }

    /// Returns everything collected so far as 16 kHz samples, and empties the buffer.
    func take() -> [Float] {
        let (chunk, rate) = lock.withLock { () -> ([Float], Double) in
            defer { samples.removeAll(keepingCapacity: true) }
            return (samples, self.rate)
        }
        guard !chunk.isEmpty, abs(rate - 16000) > 1 else { return chunk }
        return Resampler.resample(chunk, from: rate, to: 16000)
    }

    func reset() {
        lock.withLock { samples.removeAll() }
    }
}
