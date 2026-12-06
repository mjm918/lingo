import AppKit
import Observation

enum ConversationMode: String, CaseIterable, Identifiable {
    case meeting, inPerson

    var id: String { rawValue }

    var title: String {
        switch self {
        case .meeting: return "Meeting"
        case .inPerson: return "In person"
        }
    }

    var detail: String {
        switch self {
        case .meeting: return "Zoom, Google Meet, Teams, calls. Hears your computer's sound and your microphone."
        case .inPerson: return "People in the room. Hears them through your microphone and tells voices apart."
        }
    }

    var symbol: String {
        switch self {
        case .meeting: return "video.fill"
        case .inPerson: return "person.2.fill"
        }
    }
}

/// Everything the conversation panel shows.
@Observable @MainActor
final class ConversationModel {
    enum State {
        case ready, starting, live, stopped
    }

    struct Speaker: Hashable {
        let key: String
        let index: Int
        let isMe: Bool
    }

    struct Line: Identifiable {
        let id: Int
        let speaker: Speaker
        let time: Date
        var original: String
        var english: String?
        var languageName: String?
        var failed = false

        var showsOriginal: Bool {
            guard let english else { return false }
            return english.trimmed.lowercased() != original.trimmed.lowercased()
        }
    }

    var mode: ConversationMode = Preferences.conversationMode
    /// The language lines are translated into.
    var target = Preferences.targetLanguage
    var state: State = .ready
    var startedAt: Date?
    var status = ""
    var problem: String?
    var lines: [Line] = []
    var theirPartial = ""
    var myPartial = ""
    var theirLevel: Float = 0
    var myLevel: Float = 0
    var copied = false

    var isLive: Bool { state == .live || state == .starting }

    /// "You", "Them" (one other person in a meeting), or "Speaker 2".
    func label(for speaker: Speaker) -> String {
        if speaker.isMe { return "You" }
        if mode == .meeting {
            let others = Set(lines.map(\.speaker).filter { !$0.isMe })
            if others.count <= 1 { return "Them" }
        }
        return "Speaker \(speaker.index + 1)"
    }

    /// The whole conversation as plain text, for copying.
    func transcript() -> String {
        let time = DateFormatter()
        time.dateFormat = "HH:mm:ss"
        let day = DateFormatter()
        day.dateStyle = .medium
        day.timeStyle = .short
        var text = "Conversation · \(mode.title) · \(day.string(from: startedAt ?? Date()))\n\n"
        for line in lines {
            let language = line.languageName.map { " (\($0))" } ?? ""
            text += "[\(time.string(from: line.time))] \(label(for: line.speaker))\(language): \(line.original)\n"
            if line.showsOriginal, let english = line.english {
                text += "    → \(english)\n"
            }
        }
        return text
    }
}

/// Runs a live conversation: one or two audio feeds → ElevenLabs → Claude, line by line.
/// Meeting: computer sound is "them", the microphone is "you".
/// In person: the microphone hears everyone, and ElevenLabs tells the voices apart.
@MainActor
final class ConversationSession {
    private enum Source: String {
        case computer, myMic, room
    }

    let model = ConversationModel()
    var onStateChange: (() -> Void)?

    private let computerAudio = AppAudioRecorder()
    private let mic = MicRecorder()
    private var channels: [TranscriptionChannel] = []
    private var speakers: [String: ConversationModel.Speaker] = [:]
    private var lastSpeakerID: [Source: String] = [:]
    private var nextLineID = 0
    private var autoStop: Task<Void, Never>?
    /// Goes up when the language changes, so translations into the old one are dropped.
    private var generation = 0
    private var retranslation: Task<Void, Never>?

    static let maxHours: UInt64 = 2

    var isRunning: Bool { model.isLive }

    init() {
        computerAudio.keepsSamples = false
        computerAudio.onUnexpectedStop = { [weak self] error in
            Task { @MainActor in self?.fail("Stopped hearing the computer's sound: \(error.localizedDescription)") }
        }
    }

    func start() async {
        guard !model.isLive else { return }
        guard let apiKey = Keychain.elevenLabsKey else {
            model.problem = "Add your ElevenLabs API key in Settings."
            return
        }
        guard Keychain.claudeKey != nil else {
            model.problem = TranslatorError.noKey.localizedDescription
            return
        }
        let mode = model.mode
        Preferences.conversationMode = mode
        model.problem = nil
        model.state = .starting
        model.status = "Starting…"
        onStateChange?()

        guard await Permissions.requestMicrophone() else {
            Permissions.open(.microphone)
            fail("Allow Lingo to use the microphone: System Settings › Privacy & Security › Microphone. Then press Start again.")
            return
        }

        if mode == .meeting {
            guard Permissions.hasScreenRecording else {
                Permissions.requestScreenRecording()
                fail("Allow Lingo to hear your computer's sound: System Settings › Privacy & Security › Screen & System Audio Recording.")
                return
            }
            let channel = makeChannel(for: .computer)
            computerAudio.onSamples = { [buffer = channel.buffer] samples, rate in buffer.append(samples, rate: rate) }
            computerAudio.onLevel = { [weak model] level in
                Task { @MainActor in model?.theirLevel = level }
            }
            do {
                _ = try await computerAudio.start(app: nil, allSound: true)
            } catch {
                fail("Could not hear the computer's sound: \(error.localizedDescription)")
                return
            }
            guard model.state == .starting else { return } // stopped while starting
            channel.start(apiKey: apiKey)
        }

        let micChannel = makeChannel(for: mode == .meeting ? .myMic : .room)
        mic.onSamples = { [buffer = micChannel.buffer] samples, rate in buffer.append(samples, rate: rate) }
        mic.onLevel = { [weak model] level in
            Task { @MainActor in model?.myLevel = level }
        }
        do {
            try mic.start()
        } catch {
            fail("Could not use the microphone: \(error.localizedDescription)")
            return
        }
        micChannel.start(apiKey: apiKey)

        model.state = .live
        model.startedAt = model.startedAt ?? Date()
        onStateChange?()
        autoStop = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.maxHours * 3600 * 1_000_000_000)
            guard !Task.isCancelled else { return }
            self?.fail("Conversations stop after \(Self.maxHours) hours. Press Start again to go on.")
        }
    }

    func stop() {
        guard model.isLive else { return }
        autoStop?.cancel()
        channels.forEach { $0.stop() }
        channels.removeAll()
        mic.stop()
        Task { _ = await computerAudio.stop() }
        model.state = .stopped
        model.theirPartial = ""
        model.myPartial = ""
        model.theirLevel = 0
        model.myLevel = 0
        if model.problem == nil { model.status = "Stopped" }
        onStateChange?()
    }

    private func fail(_ message: String) {
        model.problem = message
        model.status = "Stopped"
        if model.isLive {
            stop()
        } else {
            model.state = .stopped
            onStateChange?()
        }
    }

    // MARK: - Channels

    private func makeChannel(for source: Source) -> TranscriptionChannel {
        let channel = TranscriptionChannel(options: RealtimeOptions(speakerLabels: source != .myMic))
        channel.onPartial = { [weak self] text in
            guard let model = self?.model else { return }
            if source == .myMic { model.myPartial = text } else { model.theirPartial = text }
        }
        channel.onSegment = { [weak self] segment in self?.add(segment, from: source) }
        channel.onStatus = { [weak self] status in
            guard let model = self?.model, model.isLive else { return }
            switch status {
            case .connecting: model.status = "Connecting…"
            case .live: model.status = "Live"
            case .reconnecting: model.status = "Reconnecting…"
            }
        }
        channel.onFatal = { [weak self] message in self?.fail(message) }
        channels.append(channel)
        return channel
    }

    // MARK: - Lines

    private func add(_ segment: RealtimeSegment, from source: Source) {
        guard model.isLive else { return }
        let turns = segment.turns.isEmpty ? [RealtimeSegment.Turn(speaker: nil, text: segment.text)] : segment.turns
        for turn in turns {
            let text = turn.text.trimmed
            guard !text.isEmpty else { continue }

            // Without headphones the microphone also hears the meeting. Keep the computer's copy.
            if source == .myMic, isEcho(text, ofMine: false) { continue }
            if source == .computer { removeEchoes(of: text) }

            var line = ConversationModel.Line(
                id: nextLineID, speaker: speaker(for: source, id: turn.speaker), time: Date(), original: text
            )
            nextLineID += 1
            if segment.isEnglish && Preferences.targetIsEnglish {
                line.english = text
                line.languageName = "English"
            }
            model.lines.append(line)
            if line.english == nil { translate(line) }
        }
    }

    private func speaker(for source: Source, id: String?) -> ConversationModel.Speaker {
        if source == .myMic {
            return speakers["me"] ?? {
                let me = ConversationModel.Speaker(key: "me", index: 0, isMe: true)
                speakers["me"] = me
                return me
            }()
        }
        // Segments without a speaker label belong to whoever spoke last.
        let id = id ?? lastSpeakerID[source] ?? "speaker_0"
        lastSpeakerID[source] = id
        let key = "\(source.rawValue):\(id)"
        if let known = speakers[key] { return known }
        let index = speakers.values.filter { !$0.isMe }.count
        let speaker = ConversationModel.Speaker(key: key, index: index, isMe: false)
        speakers[key] = speaker
        return speaker
    }

    private func isEcho(_ text: String, ofMine mine: Bool) -> Bool {
        let cutoff = Date().addingTimeInterval(-15)
        return model.lines.reversed().prefix(12).contains { line in
            line.time > cutoff && line.speaker.isMe == mine && Self.similar(line.original, text)
        }
    }

    private func removeEchoes(of text: String) {
        let cutoff = Date().addingTimeInterval(-15)
        model.lines.removeAll { $0.speaker.isMe && $0.time > cutoff && Self.similar($0.original, text) }
    }

    /// True when most words of the shorter text also appear in the other.
    static func similar(_ a: String, _ b: String) -> Bool {
        func words(_ text: String) -> Set<String> {
            Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count > 1 })
        }
        let x = words(a), y = words(b)
        guard x.count >= 2, y.count >= 2 else { return a.trimmed.lowercased() == b.trimmed.lowercased() }
        let shared = x.intersection(y).count
        return Double(shared) / Double(min(x.count, y.count)) >= 0.6
    }

    /// Translates the lines already said, and the ones still to come, into `language`.
    func changeLanguage(to language: String) {
        UserDefaults.standard.set(language, forKey: "targetLanguage")
        guard model.target != language else { return }
        model.target = language
        generation += 1
        retranslation?.cancel()
        for index in model.lines.indices {
            model.lines[index].failed = false
            let said = model.lines[index].languageName
            // A line already in the new language needs no translation.
            model.lines[index].english = said?.lowercased() == language.lowercased() ? model.lines[index].original : nil
        }
        // Newest first, since those are on screen, and a few at a time so Claude isn't flooded.
        let waiting = Array(model.lines.filter { $0.english == nil }.reversed())
        retranslation = Task { [weak self] in
            await withTaskGroup(of: Void.self) { group in
                for (index, line) in waiting.enumerated() {
                    if Task.isCancelled { break }
                    if index >= 4 { await group.next() }
                    group.addTask { await self?.translateNow(line) }
                }
            }
        }
    }

    private func translate(_ line: ConversationModel.Line) {
        Task { [weak self] in await self?.translateNow(line) }
    }

    private func translateNow(_ line: ConversationModel.Line) async {
        let generation = generation
        let context = model.lines.filter { $0.id < line.id }.suffix(4).map {
            "\(model.label(for: $0.speaker)): \($0.original)"
        }
        do {
            let result = try await ClaudeTranslator.shared.translate(
                line.original, kind: .speech, context: context, model: Preferences.liveModel
            )
            guard generation == self.generation else { return } // the language changed meanwhile
            update(line.id) {
                $0.english = result.translation
                $0.languageName = result.sourceLanguage
            }
        } catch {
            guard generation == self.generation else { return }
            update(line.id) { $0.failed = true }
            if let error = error as? TranslatorError, error == .noKey || error == .badKey {
                fail(error.localizedDescription)
            }
        }
    }

    private func update(_ id: Int, _ change: (inout ConversationModel.Line) -> Void) {
        guard let index = model.lines.firstIndex(where: { $0.id == id }) else { return }
        change(&model.lines[index])
    }
}
