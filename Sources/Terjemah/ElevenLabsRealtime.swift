import Foundation

/// One finished stretch of speech from ElevenLabs.
struct RealtimeSegment: Sendable {
    struct Turn: Sendable {
        var speaker: String?
        var text: String
    }

    var text: String
    /// ElevenLabs' guess, e.g. "en", "ms", "id". Malay is sometimes reported as "id".
    var language: String?
    /// The segment split by speaker (only when speaker labels are on).
    var turns: [Turn] = []

    var isEnglish: Bool { language.map { $0.hasPrefix("en") } ?? false }
}

/// What the ElevenLabs live speech-to-text connection reports back.
enum RealtimeEvent: Sendable {
    case started
    case partial(String)
    case segment(RealtimeSegment)
    /// `kind` is ElevenLabs' message_type, e.g. "auth_error", "quota_exceeded".
    case failed(kind: String, message: String)
    case closed(String?)
}

struct RealtimeOptions: Sendable {
    /// Label who is speaking ("speaker_0", "speaker_1"…). Only scribe_v3_live supports it.
    var speakerLabels = false
}

/// A WebSocket connection to ElevenLabs realtime speech-to-text (Scribe).
/// Send 16 kHz mono 16-bit PCM; get back partial text while people speak,
/// and a finished segment after each pause.
/// API: wss://api.elevenlabs.io/v1/speech-to-text/realtime
final class ElevenLabsRealtime: @unchecked Sendable {
    static let model = "scribe_v3_live"
    static let sampleRate = 16000

    private let options: RealtimeOptions
    private let onEvent: @Sendable (RealtimeEvent) -> Void
    private let queue = DispatchQueue(label: "app.terjemah.elevenlabs")
    private var task: URLSessionWebSocketTask?
    private var closedByUs = false

    // A finished segment comes as up to three messages (committed_transcript,
    // committed_transcript_with_timestamps, diarized_transcript), in no fixed order.
    // They are merged and sent on together a moment after the first one arrives.
    private var pending: RealtimeSegment?
    private var pendingID = 0

    init(options: RealtimeOptions = RealtimeOptions(), onEvent: @escaping @Sendable (RealtimeEvent) -> Void) {
        self.options = options
        self.onEvent = onEvent
    }

    func connect(apiKey: String) {
        var components = URLComponents(string: "wss://api.elevenlabs.io/v1/speech-to-text/realtime")!
        var query = [
            URLQueryItem(name: "model_id", value: Self.model),
            URLQueryItem(name: "audio_format", value: "pcm_16000"),
            // Finish a segment when the speaker pauses.
            URLQueryItem(name: "commit_strategy", value: "vad"),
            URLQueryItem(name: "vad_silence_threshold_secs", value: "0.6"),
            URLQueryItem(name: "include_language_detection", value: "true"),
        ]
        if options.speakerLabels {
            query.append(URLQueryItem(name: "diarize", value: "true"))
            query.append(URLQueryItem(name: "include_timestamps", value: "true"))
        }
        components.queryItems = query
        var request = URLRequest(url: components.url!)
        request.setValue(apiKey, forHTTPHeaderField: "xi-api-key")
        let task = URLSession.shared.webSocketTask(with: request)
        queue.sync {
            self.task = task
            closedByUs = false
        }
        task.resume()
        receive(on: task)
    }

    /// Sends one chunk of 16-bit little-endian PCM (about 0.1 to 1 second of audio).
    func send(pcm: Data) {
        let message: [String: Any] = [
            "message_type": "input_audio_chunk",
            "audio_base_64": pcm.base64EncodedString(),
            "commit": false,
            "sample_rate": Self.sampleRate,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: message),
              let text = String(data: data, encoding: .utf8),
              let task = queue.sync(execute: { self.task }) else { return }
        task.send(.string(text)) { _ in }
    }

    /// Float samples (-1...1) to 16-bit little-endian PCM.
    static func pcm16(_ samples: [Float]) -> Data {
        let ints = samples.map { Int16(max(-1, min(1, $0)) * Float(Int16.max)) }
        return ints.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    func close() {
        let task = queue.sync { () -> URLSessionWebSocketTask? in
            closedByUs = true
            defer { self.task = nil }
            return self.task
        }
        task?.cancel(with: .normalClosure, reason: nil)
    }

    // MARK: - Receiving

    private func receive(on task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case let .success(message):
                let data: Data
                switch message {
                case let .string(text): data = Data(text.utf8)
                case let .data(raw): data = raw
                @unknown default: data = Data()
                }
                self.queue.async { self.handle(data) }
                self.receive(on: task)
            case let .failure(error):
                self.queue.async {
                    guard !self.closedByUs else { return }
                    self.flushPending()
                    // A refused handshake shows up here; the HTTP status tells us why.
                    let status = (task.response as? HTTPURLResponse)?.statusCode ?? 0
                    if status == 401 || status == 403 {
                        self.onEvent(.failed(kind: "auth_error", message: "The API key was not accepted."))
                    } else {
                        self.onEvent(.closed(error.localizedDescription))
                    }
                }
            }
        }
    }

    /// Runs on `queue`.
    private func handle(_ data: Data) {
        guard !closedByUs,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = json["message_type"] as? String else { return }
        let text = (json["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        switch type {
        case "session_started":
            onEvent(.started)
        case "partial_transcript":
            onEvent(.partial(text))
        case "committed_transcript":
            merge(text: text)
        case "committed_transcript_with_timestamps":
            merge(text: text, language: json["language_code"] as? String, words: json["words"] as? [[String: Any]])
        case "diarized_transcript":
            merge(text: text, words: json["words"] as? [[String: Any]])
        case "warning", "keyterms_updated", "speakers_merged", "speaker_names":
            break
        default:
            if let message = json["error"] as? String {
                flushPending()
                onEvent(.failed(kind: type, message: message))
            }
        }
    }

    private func merge(text: String, language: String? = nil, words: [[String: Any]]? = nil) {
        if let current = pending, !current.text.isEmpty, !text.isEmpty, current.text != text {
            flushPending()
        }
        var segment = pending ?? RealtimeSegment(text: text)
        if segment.text.isEmpty { segment.text = text }
        if let language { segment.language = language }
        if let words {
            let turns = Self.turns(from: words)
            if turns.contains(where: { $0.speaker != nil }) { segment.turns = turns }
        }
        let isNew = pending == nil
        pending = segment
        if isNew {
            pendingID += 1
            let id = pendingID
            queue.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                guard let self, self.pendingID == id else { return }
                self.flushPending()
            }
        }
    }

    private func flushPending() {
        guard let segment = pending else { return }
        pending = nil
        pendingID += 1
        guard !segment.text.isEmpty, !closedByUs else { return }
        onEvent(.segment(segment))
    }

    /// Groups words into runs by the same speaker.
    private static func turns(from words: [[String: Any]]) -> [RealtimeSegment.Turn] {
        var turns: [RealtimeSegment.Turn] = []
        for word in words {
            guard let text = word["text"] as? String else { continue }
            let speaker = word["speaker_id"] as? String
            if let last = turns.last, last.speaker == speaker || (word["type"] as? String) == "spacing" {
                turns[turns.count - 1].text += text
            } else {
                turns.append(.init(speaker: speaker, text: text))
            }
        }
        return turns
            .map { .init(speaker: $0.speaker, text: $0.text.trimmingCharacters(in: .whitespacesAndNewlines)) }
            .filter { !$0.text.isEmpty }
    }

    // MARK: - Key check

    /// Opens a connection and waits for the session to start. Returns nil if the key works,
    /// or a message saying what went wrong.
    static func check(apiKey: String) async -> String? {
        let box = CheckBox()
        let connection = ElevenLabsRealtime { event in
            switch event {
            case .started: box.finish(nil)
            case let .failed(kind, message): box.finish(kind == "auth_error" ? "ElevenLabs did not accept the API key." : message)
            case let .closed(reason): box.finish(reason ?? "The connection closed.")
            default: break
            }
        }
        connection.connect(apiKey: apiKey)
        Task {
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            box.finish("No answer from ElevenLabs. Check your internet connection.")
        }
        let result = await box.value()
        connection.close()
        return result
    }
}

/// Holds the first result of a check and hands it to the one waiting caller.
private final class CheckBox: @unchecked Sendable {
    private let lock = NSLock()
    private var result: String??
    private var waiter: CheckedContinuation<String?, Never>?

    func finish(_ value: String?) {
        let waiter = lock.withLock { () -> CheckedContinuation<String?, Never>? in
            guard result == nil else { return nil }
            result = .some(value)
            defer { self.waiter = nil }
            return self.waiter
        }
        waiter?.resume(returning: value)
    }

    func value() async -> String? {
        await withCheckedContinuation { continuation in
            let ready = lock.withLock { () -> String?? in
                if let result { return result }
                waiter = continuation
                return nil
            }
            if let ready { continuation.resume(returning: ready) }
        }
    }
}
