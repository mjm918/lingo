import AppKit
import Observation

/// What the subtitle bar shows.
@Observable @MainActor
final class SubtitleModel {
    struct Line: Identifiable {
        let id: Int
        var original: String
        var english: String?
        var failed = false
    }

    var appName = ""
    var status = "Connecting to ElevenLabs…"
    var partial = ""
    var lines: [Line] = []
    var language: String?
    /// The language subtitles are translated into.
    var target = Preferences.targetLanguage
    var problem: String?
    var isRunning = true

    /// The newest translated line, shown big.
    var currentEnglish: Line? { lines.last { $0.english != nil } }

    /// The translated line before it, shown smaller above.
    var previousEnglish: Line? {
        guard let current = currentEnglish,
              let index = lines.firstIndex(where: { $0.id == current.id }) else { return nil }
        return lines[..<index].last { $0.english != nil }
    }

    /// What is being heard right now, or the newest sentence.
    var heardNow: String { partial.isEmpty ? (lines.last?.original ?? "") : partial }

    /// True while the newest sentence is still being translated.
    var isTranslating: Bool {
        guard let last = lines.last else { return false }
        return last.english == nil && !last.failed
    }
}

/// Live subtitles: app sound → ElevenLabs speech-to-text → Claude translation, sentence by sentence.
@MainActor
final class LiveSubtitles {
    private let panels: NotchController
    private let recorder = AppAudioRecorder()
    private let channel = TranscriptionChannel()
    private var autoStop: Task<Void, Never>?
    private var model: SubtitleModel?
    private var nextLineID = 0

    private(set) var isRunning = false
    var onStateChange: (() -> Void)?

    static let maxMinutes: UInt64 = 60

    init(panels: NotchController) {
        self.panels = panels
        recorder.keepsSamples = false
        recorder.onSamples = { [buffer = channel.buffer] samples, rate in buffer.append(samples, rate: rate) }
        recorder.onUnexpectedStop = { [weak self] error in
            Task { @MainActor in self?.fail("Listening stopped: \(error.localizedDescription)") }
        }
        channel.onPartial = { [weak self] text in self?.model?.partial = text }
        channel.onSegment = { [weak self] segment in self?.add(segment) }
        channel.onStatus = { [weak self] status in
            guard let model = self?.model else { return }
            switch status {
            case .connecting: model.status = "Connecting to ElevenLabs…"
            case .live: model.status = "Listening to \(model.appName)"
            case .reconnecting: model.status = "Reconnecting…"
            }
        }
        channel.onFatal = { [weak self] message in self?.fail(message) }
    }

    func start(app: NSRunningApplication?) async throws {
        guard !isRunning, let apiKey = Keychain.elevenLabsKey else { return }
        isRunning = true
        onStateChange?()

        let model = SubtitleModel()
        self.model = model
        nextLineID = 0

        do {
            model.appName = try await recorder.start(app: app, allSound: Preferences.listenToAllSound)
        } catch {
            isRunning = false
            self.model = nil
            onStateChange?()
            throw error
        }
        panels.showSubtitles(model, onStop: { [weak self] in self?.stop() }, onClose: { [weak self] in
            self?.stop()
            self?.panels.hideSubtitles()
        }, onChangeLanguage: { [weak self] language in self?.changeLanguage(to: language) })
        channel.start(apiKey: apiKey)
        autoStop = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.maxMinutes * 60 * 1_000_000_000)
            guard !Task.isCancelled else { return }
            self?.fail("Live subtitles stop after \(Self.maxMinutes) minutes. Press ⌃⌥S to start again.")
        }
    }

    /// Stops listening. The subtitle bar stays until closed, so the last lines can still be read.
    func stop() {
        guard isRunning else { return }
        isRunning = false
        autoStop?.cancel()
        channel.stop()
        Task { _ = await recorder.stop() }
        model?.isRunning = false
        model?.partial = ""
        if model?.problem == nil { model?.status = "Stopped" }
        onStateChange?()
    }

    private func fail(_ message: String) {
        model?.problem = message
        model?.status = "Stopped"
        stop()
    }

    private func add(_ segment: RealtimeSegment) {
        guard isRunning, let model else { return }
        let sentence = segment.text.trimmed
        guard !sentence.isEmpty else { return }
        let context = model.lines.suffix(3).map(\.original)
        var line = SubtitleModel.Line(id: nextLineID, original: sentence)
        nextLineID += 1
        // Already English: no need to ask Claude.
        if segment.isEnglish && Preferences.targetIsEnglish {
            line.english = sentence
        }
        model.lines.append(line)
        if model.lines.count > 40 { model.lines.removeFirst(model.lines.count - 40) }
        if line.english == nil { translate(line, context: context) }
    }

    /// New lines come in `language`; the two on screen are translated again.
    func changeLanguage(to language: String) {
        UserDefaults.standard.set(language, forKey: "targetLanguage")
        guard let model, model.target != language else { return }
        model.target = language
        for line in model.lines.suffix(2) {
            let context = model.lines.filter { $0.id < line.id }.suffix(3).map(\.original)
            translate(line, context: context)
        }
    }

    private func translate(_ line: SubtitleModel.Line, context: [String]) {
        let target = model?.target
        Task { [weak self] in
            do {
                let result = try await ClaudeTranslator.shared.translate(
                    line.original, kind: .speech, context: context, model: Preferences.liveModel
                )
                guard self?.model?.target == target else { return } // the language changed meanwhile
                self?.update(line.id) { $0.english = result.translation }
                self?.model?.language = result.sourceLanguage
            } catch {
                self?.update(line.id) { $0.failed = true }
                if let error = error as? TranslatorError, error == .noKey || error == .badKey {
                    self?.fail(error.localizedDescription)
                }
            }
        }
    }

    private func update(_ id: Int, _ change: (inout SubtitleModel.Line) -> Void) {
        guard let model, let index = model.lines.firstIndex(where: { $0.id == id }) else { return }
        change(&model.lines[index])
    }
}
