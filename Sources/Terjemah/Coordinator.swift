import AppKit
import Observation
import SwiftUI

/// One translation shown in a popup: what was captured, and how far along it is.
@Observable @MainActor
final class ResultModel: Identifiable {
    enum Phase {
        case working(String, Double?)
        case done
        case failed(String, ErrorAction?)
    }

    let id = UUID()
    let kind: SourceKind
    var title: String
    var subtitle: String
    var original: String?
    var translation: String?
    var sourceLanguage: String?
    var phase: Phase = .working("Working…", nil)
    var copied: String?

    init(kind: SourceKind, title: String, subtitle: String = "") {
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
    }
}

enum ErrorAction {
    case openSettings, openSpeechSettings, openAccessibility, openScreenRecording

    var title: String {
        switch self {
        case .openSettings, .openSpeechSettings: return "Open Settings"
        case .openAccessibility: return "Allow in System Settings"
        case .openScreenRecording: return "Allow in System Settings"
        }
    }
}

@Observable @MainActor
final class ListeningModel {
    let appName: String
    let startedAt = Date()
    var level: Float = 0

    init(appName: String) { self.appName = appName }
}

/// Runs each feature: highlighted text, app audio, and text on screen.
@MainActor
final class Coordinator {
    private let panels = NotchController()
    private let recorder = AppAudioRecorder()
    private let live: LiveSubtitles
    private var conversation: ConversationSession?
    private var listening: ListeningModel?
    private var autoStop: Task<Void, Never>?

    private(set) var history: [ResultModel] = []
    var isListening: Bool { listening != nil }
    var isLive: Bool { live.isRunning }
    var isConversing: Bool { conversation?.isRunning ?? false }
    /// True while Lingo is in use, so an update waits: recording, subtitles, a conversation,
    /// anything open in the notch, or the pointer on it.
    var isBusy: Bool {
        isListening || isLive || isConversing || panels.model.face.key != "idle" || panels.model.hovering
    }
    var onStateChange: (() -> Void)?

    static let maxRecordingSeconds: UInt64 = 300

    init() {
        live = LiveSubtitles(panels: panels)
        live.onStateChange = { [weak self] in self?.onStateChange?() }
        panels.onAction = { [weak self] action in self?.perform(action) }
        panels.model.onRun = { [weak self] shortcut in self?.run(shortcut) }
        panels.model.onSettings = { SettingsWindowController.shared.show() }
        panels.model.onChangeLanguage = { [weak self] result, language in self?.retranslate(result, into: language) }
        recorder.onUnexpectedStop = { [weak self] error in
            Task { @MainActor in self?.stopListening(failure: error) }
        }
    }

    func run(_ shortcut: Shortcut) {
        switch shortcut {
        case .translateSelection: translateSelection()
        case .listen: toggleListening()
        case .screenArea: translateScreenArea()
        case .liveSubtitles: liveSubtitles()
        case .conversation: toggleConversation()
        case .showShortcuts: toggleShortcuts()
        }
    }

    /// Only one thing can listen at a time. Returns a message if something already is.
    private func busyMessage(except: Shortcut) -> String? {
        if except != .listen, isListening { return "Press ⌃⌥L to finish the current recording first." }
        if except != .liveSubtitles, live.isRunning { return "Press ⌃⌥S to stop live subtitles first." }
        if except != .conversation, isConversing { return "Press ⌃⌥C to stop the conversation first." }
        return nil
    }

    // MARK: - Highlighted text  (⌃⌥T)

    func translateSelection() {
        Task {
            guard Permissions.hasAccessibility else {
                Permissions.promptAccessibility()
                showProblem(
                    title: "Allow Lingo to read highlighted text",
                    message: "Turn on Lingo in System Settings › Privacy & Security › Accessibility, then try again.",
                    action: .openAccessibility
                )
                return
            }
            let app = FrontAppTracker.shared.target
            let appName = app?.localizedName ?? ""
            guard let text = await SelectionReader.selectedText(in: app), !text.trimmed.isEmpty else {
                showProblem(title: "Nothing selected", message: "Highlight some text first, then press ⌃⌥T.", action: nil, transient: true)
                return
            }
            let model = ResultModel(kind: .text, title: "Selected text", subtitle: appName.isEmpty ? "" : "From \(appName)")
            model.original = text.trimmed
            panels.showResult(model, transient: true)
            await translate(model)
        }
    }

    // MARK: - App audio  (⌃⌥L)

    func toggleListening() {
        if isListening { stopListening() } else { startListening() }
    }

    private func startListening() {
        guard !isListening else { return }
        if let busy = busyMessage(except: .listen) {
            showProblem(title: "Already listening", message: busy, action: nil, transient: true)
            return
        }
        guard Keychain.elevenLabsKey != nil else {
            showProblem(
                title: "Add your ElevenLabs API key",
                message: "Voice notes and videos are turned into text by ElevenLabs. Paste your API key in Settings › Speech.",
                action: .openSpeechSettings
            )
            return
        }
        guard Permissions.hasScreenRecording else {
            Permissions.requestScreenRecording()
            showProblem(
                title: "Allow Lingo to hear app sound",
                message: "Turn on Lingo in System Settings › Privacy & Security › Screen & System Audio Recording. macOS may ask you to reopen the app.",
                action: .openScreenRecording
            )
            return
        }
        let app = FrontAppTracker.shared.target
        let placeholder = ListeningModel(appName: app?.localizedName ?? "all sound")
        listening = placeholder
        onStateChange?()

        Task {
            do {
                let label = try await recorder.start(app: app, allSound: Preferences.listenToAllSound)
                guard listening === placeholder else { _ = await recorder.stop(); return }
                let model = ListeningModel(appName: label)
                listening = model
                recorder.onLevel = { level in
                    Task { @MainActor in model.level = level }
                }
                panels.showPill(model) { [weak self] in self?.stopListening() }
                autoStop?.cancel()
                autoStop = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: Self.maxRecordingSeconds * 1_000_000_000)
                    guard !Task.isCancelled else { return }
                    self?.stopListening()
                }
            } catch {
                listening = nil
                onStateChange?()
                showProblem(title: "Could not start listening", message: error.localizedDescription, action: .openScreenRecording)
            }
        }
    }

    func stopListening(failure: Error? = nil) {
        guard let current = listening else { return }
        listening = nil
        autoStop?.cancel()
        recorder.onLevel = nil
        panels.hidePill()
        onStateChange?()

        Task {
            let samples = await recorder.stop()
            let seconds = Double(samples.count) / AppAudioRecorder.sampleRate
            let model = ResultModel(kind: .speech, title: "Audio · \(Self.duration(seconds))", subtitle: "From \(current.appName)")
            panels.showResult(model, transient: false)

            if let failure, samples.isEmpty {
                model.phase = .failed("Listening stopped: \(failure.localizedDescription)", nil)
                return
            }
            let peak = samples.reduce(Float(0)) { max($0, abs($1)) }
            guard seconds >= 0.5, peak > 0.003 else {
                model.phase = .failed(
                    "No sound was heard from \(current.appName). Press ⌃⌥L, play the voice note or video, then press ⌃⌥L again. If the app still sounds silent, turn on “Listen to all sound” in Settings.",
                    nil
                )
                return
            }

            guard let apiKey = Keychain.elevenLabsKey else {
                model.phase = .failed("Add your ElevenLabs API key in Settings › Speech.", .openSpeechSettings)
                return
            }
            model.phase = .working("Turning speech into text…", nil)
            do {
                let result = try await SpeechTranscriber.transcribe(samples, apiKey: apiKey)
                guard !result.text.isEmpty else {
                    model.phase = .failed("Couldn't make out any words in the audio.", nil)
                    return
                }
                model.original = result.text
                await translate(model)
            } catch {
                model.phase = .failed("Speech to text failed: \(error.localizedDescription)", nil)
            }
        }
    }

    // MARK: - Text on screen  (⌃⌥A)

    /// True from the crosshair until the text is read, so a second press doesn't start another.
    private var readingScreen = false

    func translateScreenArea(testArea: CGRect? = nil) {
        guard !readingScreen else { return }
        readingScreen = true
        Task {
            defer { readingScreen = false }
            guard Permissions.hasScreenRecording else {
                Permissions.requestScreenRecording()
                showProblem(
                    title: "Allow Lingo to read the screen",
                    message: "Turn on Lingo in System Settings › Privacy & Security › Screen & System Audio Recording.",
                    action: .openScreenRecording
                )
                return
            }
            do {
                guard let image = try await ScreenTextReader.pickArea(area: testArea) else { return } // Esc
                // Show something straight away: reading a big area can take a few seconds.
                let model = ResultModel(kind: .image, title: "Text in selected area")
                model.phase = .working("Reading the text…", nil)
                panels.showResult(model, transient: false)
                let text = try await ScreenTextReader.read(image)
                guard !text.trimmed.isEmpty else {
                    model.phase = .failed("No text was found in that area.", nil)
                    panels.showResult(model, transient: true)
                    return
                }
                model.original = text.trimmed
                await translate(model)
            } catch {
                showProblem(title: "Could not read the screen", message: error.localizedDescription, action: nil)
            }
        }
    }

    // MARK: - Live subtitles  (⌃⌥S)

    func liveSubtitles() {
        if live.isRunning {
            live.stop()
            return
        }
        if let busy = busyMessage(except: .liveSubtitles) {
            showProblem(title: "Already listening", message: busy, action: nil, transient: true)
            return
        }
        guard Keychain.elevenLabsKey != nil else {
            showProblem(
                title: "Add your ElevenLabs API key",
                message: "Live subtitles use ElevenLabs to turn speech into text as it plays. Paste your API key in Settings › Speech.",
                action: .openSpeechSettings
            )
            return
        }
        guard Keychain.claudeKey != nil else {
            showProblem(title: "Add your Claude API key", message: TranslatorError.noKey.localizedDescription, action: .openSettings)
            return
        }
        guard Permissions.hasScreenRecording else {
            Permissions.requestScreenRecording()
            showProblem(
                title: "Allow Lingo to hear app sound",
                message: "Turn on Lingo in System Settings › Privacy & Security › Screen & System Audio Recording. macOS may ask you to reopen the app.",
                action: .openScreenRecording
            )
            return
        }
        let app = FrontAppTracker.shared.target
        Task {
            do {
                try await live.start(app: app)
            } catch {
                showProblem(title: "Could not start live subtitles", message: error.localizedDescription, action: .openScreenRecording)
            }
        }
    }

    // MARK: - Conversation  (⌃⌥C): open → start → stop → close

    func toggleConversation() {
        if let session = conversation {
            switch session.model.state {
            case .ready, .stopped where session.model.lines.isEmpty:
                Task { await session.start() }
            case .live, .starting:
                session.stop()
            case .stopped:
                closeConversation()
            }
            return
        }
        if let busy = busyMessage(except: .conversation) {
            showProblem(title: "Already listening", message: busy, action: nil, transient: true)
            return
        }
        guard Keychain.elevenLabsKey != nil else {
            showProblem(
                title: "Add your ElevenLabs API key",
                message: "Conversations use ElevenLabs to turn speech into text as people talk. Paste your API key in Settings.",
                action: .openSettings
            )
            return
        }
        guard Keychain.claudeKey != nil else {
            showProblem(title: "Add your Claude API key", message: TranslatorError.noKey.localizedDescription, action: .openSettings)
            return
        }
        let session = ConversationSession()
        session.onStateChange = { [weak self] in self?.onStateChange?() }
        conversation = session
        panels.showConversation(
            session.model,
            onStart: { [weak session] in Task { await session?.start() } },
            onStop: { [weak session] in session?.stop() },
            onClose: { [weak self] in self?.closeConversation() },
            onChangeLanguage: { [weak session] language in session?.changeLanguage(to: language) }
        )
    }

    private func closeConversation() {
        conversation?.stop()
        conversation = nil
        panels.hideConversation()
        onStateChange?()
    }

    /// Self-test for ⌃⌥A without the crosshair: captures a fixed area and reports what the notch shows.
    func screenTest() async -> String {
        try? await Task.sleep(nanoseconds: 4_000_000_000) // let the launch warm-up finish, as in real use
        let start = Date()
        translateScreenArea(testArea: CGRect(x: 300, y: 200, width: 900, height: 500))
        translateScreenArea(testArea: CGRect(x: 300, y: 200, width: 900, height: 500)) // a second press: ignored
        var report = ""
        var last = ""
        while Date().timeIntervalSince(start) < 20 {
            try? await Task.sleep(nanoseconds: 100_000_000)
            var line = "face=\(panels.model.face.key.prefix(6))"
            if case let .result(result) = panels.model.face {
                line += " phase=\(result.phase) text=\(result.original?.count ?? 0) chars"
            }
            if line != last {
                report += String(format: "%.1fs ", Date().timeIntervalSince(start)) + line + "\n"
                last = line
            }
        }
        return report
    }

    /// Self-test for the language pop-up: translate, switch language, check, then put the setting back.
    func languageTest() async -> String {
        let saved = UserDefaults.standard.string(forKey: "targetLanguage")
        defer { UserDefaults.standard.set(saved, forKey: "targetLanguage") }
        UserDefaults.standard.set("English", forKey: "targetLanguage")
        let model = ResultModel(kind: .text, title: "Selected text")
        model.original = "Abang, esok pagi saya datang ambil sepuluh tong. Tolong simpan dulu, jangan jual ya."
        panels.showResult(model, transient: false)
        await translate(model)
        var report = "1: \(model.sourceLanguage ?? "-") → \(Preferences.targetLanguage): \(model.translation ?? "\(model.phase)")\n"
        retranslate(model, into: "Chinese (Simplified)")
        for _ in 0 ..< 150 {
            try? await Task.sleep(nanoseconds: 100_000_000)
            if case .done = model.phase, model.translation != nil { break }
        }
        report += "2: \(model.sourceLanguage ?? "-") → \(Preferences.targetLanguage): \(model.translation ?? "\(model.phase)")\n"
        await panels.snapshot(to: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("lingo-language-test.png"))
        return report
    }

    /// Self-test for the language pop-up in a conversation: switch twice, check every line,
    /// draw the island offscreen (no screen recording needed), then put the setting back.
    func conversationLanguageTest(picture: URL) async -> String {
        let saved = UserDefaults.standard.string(forKey: "targetLanguage")
        defer { UserDefaults.standard.set(saved, forKey: "targetLanguage") }
        UserDefaults.standard.set("English", forKey: "targetLanguage")
        let session = ConversationSession()
        let model = session.model
        let them = ConversationModel.Speaker(key: "them", index: 0, isMe: false)
        let me = ConversationModel.Speaker(key: "me", index: 0, isMe: true)
        model.mode = .meeting
        model.state = .stopped
        model.startedAt = Date()
        model.target = "English"
        model.lines = [
            .init(id: 0, speaker: them, time: Date(), original: "Selamat pagi semua, boleh dengar saya?",
                  english: "Good morning everyone, can you hear me?", languageName: "Malay"),
            .init(id: 1, speaker: me, time: Date(), original: "Yes, loud and clear.", english: "Yes, loud and clear.", languageName: "English"),
            .init(id: 2, speaker: them, time: Date(), original: "Hari ini kita bincang stok gas untuk bulan depan.",
                  english: "Today we'll discuss the gas stock for next month.", languageName: "Malay"),
        ]
        var report = ""
        for language in ["Malay", "Chinese (Simplified)"] {
            let start = Date()
            session.changeLanguage(to: language)
            for _ in 0 ..< 300 where !model.lines.allSatisfy({ $0.english != nil || $0.failed }) {
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            report += String(format: "→ %@ (%.1fs, setting: %@)\n", language, Date().timeIntervalSince(start), Preferences.targetLanguage)
            report += model.lines.map { "  \($0.original) ⇒ \($0.english ?? ($0.failed ? "FAILED" : "…"))" }.joined(separator: "\n") + "\n"
        }
        let island = NotchConversation(model: panels.model, conversation: model)
            .environment(\.colorScheme, .dark)
            .background(Color.black)
        let renderer = ImageRenderer(content: island)
        renderer.scale = 2
        if let image = renderer.cgImage,
           let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) {
            try? png.write(to: picture)
        }
        return report
    }

    func hoverTest() async -> String {
        await panels.runHoverTest()
    }

    // MARK: - Shortcut sheet  (⌃⌥/)

    func toggleShortcuts() {
        if panels.isShowingShortcuts {
            panels.hideResult()
        } else {
            panels.showShortcuts()
        }
    }

    // MARK: - Demo (Lingo --demo): shows sample panels without using the internet

    func showDemo(snapshotsTo folder: URL? = nil) {
        panels.tracksMouse = false
        let result = ResultModel(kind: .speech, title: "Audio · 0:10", subtitle: "From WhatsApp")
        result.original = "Abang, esok pagi saya datang ambil sepuluh tong. Tolong simpan dulu, jangan jual ya."
        result.translation = "Bro, I'll come pick up ten cylinders tomorrow morning. Please keep them for me, don't sell them, okay?"
        result.sourceLanguage = "Malay"
        result.phase = .done

        let pill = ListeningModel(appName: "WhatsApp")
        pill.level = 0.7

        let subtitles = SubtitleModel()
        subtitles.appName = "Safari"
        subtitles.language = "Malay"
        subtitles.status = "Listening to Safari"
        subtitles.lines = [
            .init(id: 0, original: "Selamat datang ke rancangan kami.", english: "Welcome to our show."),
            .init(id: 1, original: "Hari ini kita akan masak rendang daging.", english: "Today we're going to cook beef rendang."),
        ]
        subtitles.partial = "Pertama sekali, kita tumis bawang"

        let talk = ConversationSession().model
        talk.state = .live
        talk.status = "Live"
        talk.startedAt = Date().addingTimeInterval(-192)
        talk.theirLevel = 0.6
        talk.myLevel = 0.2
        let them = ConversationModel.Speaker(key: "computer:speaker_0", index: 0, isMe: false)
        let other = ConversationModel.Speaker(key: "computer:speaker_1", index: 1, isMe: false)
        let me = ConversationModel.Speaker(key: "me", index: 0, isMe: true)
        talk.lines = [
            .init(id: 0, speaker: them, time: Date().addingTimeInterval(-40), original: "Selamat pagi semua, boleh dengar saya?",
                  english: "Good morning everyone, can you hear me?", languageName: "Malay"),
            .init(id: 1, speaker: me, time: Date().addingTimeInterval(-30), original: "Yes, loud and clear.",
                  english: "Yes, loud and clear.", languageName: "English"),
            .init(id: 2, speaker: them, time: Date().addingTimeInterval(-12), original: "Bagus. Hari ini kita bincang stok gas untuk bulan depan.",
                  english: "Great. Today we'll discuss the gas stock for next month.", languageName: "Malay"),
            .init(id: 3, speaker: other, time: Date().addingTimeInterval(-6), original: "Stok minggu lepas cukup ke?",
                  english: "Was last week's stock enough?", languageName: "Malay"),
        ]
        talk.theirPartial = "Saya rasa kita perlu tambah"

        let steps: [(String, () -> Void)] = [
            ("menu", { self.panels.model.hovering = true; self.panels.model.hoveredAction = .conversation }),
            ("result", { self.panels.model.hovering = false; self.panels.showResult(result, transient: false) }),
            ("listening-small", { self.panels.hideResult(); self.panels.showPill(pill) {} }),
            ("listening-hover", { self.panels.model.hovering = true }),
            ("subtitles", { self.panels.hidePill(); self.panels.showSubtitles(subtitles, onStop: {}, onClose: {}) }),
            ("subtitles-small", { self.panels.model.collapsed = true }),
            ("conversation", { self.panels.hideSubtitles(); self.panels.showConversation(talk, onStart: {}, onStop: {}, onClose: {}) }),
            ("conversation-small", { self.panels.model.collapsed = true }),
            ("shortcuts", { self.panels.hideConversation(); self.panels.showShortcuts() }),
            ("idle", { self.panels.hideResult() }),
        ]
        Task {
            for (index, step) in steps.enumerated() {
                withAnimation(NotchController.spring) { step.1() }
                try? await Task.sleep(nanoseconds: folder == nil ? 3_000_000_000 : 1_200_000_000)
                if let folder {
                    await panels.snapshot(to: folder.appendingPathComponent(String(format: "%02d-%@.png", index, step.0)))
                }
            }
            panels.tracksMouse = true
            if folder != nil { NSApp.terminate(nil) }
        }
    }

    // MARK: - Shared

    func reopen(_ model: ResultModel) {
        model.copied = nil
        panels.showResult(model, transient: false)
    }

    private func translate(_ model: ResultModel) async {
        guard let text = model.original else { return }
        guard Keychain.claudeKey != nil else {
            model.phase = .failed(TranslatorError.noKey.localizedDescription, .openSettings)
            return
        }
        model.phase = .working("Translating…", nil)
        do {
            let result = try await ClaudeTranslator.shared.translate(text, kind: model.kind)
            model.translation = result.translation
            model.sourceLanguage = result.sourceLanguage
            model.phase = .done
            remember(model)
        } catch let error as TranslatorError {
            let action: ErrorAction? = (error == .noKey || error == .badKey) ? .openSettings : nil
            model.phase = .failed(error.localizedDescription, action)
        } catch {
            model.phase = .failed(error.localizedDescription, nil)
        }
    }

    /// From the language pop-up on a result: keep the new language and translate again.
    func retranslate(_ model: ResultModel, into language: String) {
        UserDefaults.standard.set(language, forKey: "targetLanguage")
        model.translation = nil
        model.copied = nil
        Task { await translate(model) }
    }

    private func remember(_ model: ResultModel) {
        history.removeAll { $0.id == model.id }
        history.insert(model, at: 0)
        if history.count > 20 { history.removeLast(history.count - 20) }
    }

    private func showProblem(title: String, message: String, action: ErrorAction?, transient: Bool = false) {
        let model = ResultModel(kind: .text, title: title)
        model.phase = .failed(message, action)
        panels.showResult(model, transient: transient)
    }

    private func perform(_ action: ErrorAction) {
        switch action {
        case .openSettings: SettingsWindowController.shared.show()
        case .openSpeechSettings: SettingsWindowController.shared.show(.speech)
        case .openAccessibility: Permissions.open(.accessibility)
        case .openScreenRecording: Permissions.open(.screenRecording)
        }
        panels.hideResult()
    }

    private static func duration(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

extension TranslatorError: Equatable {
    static func == (lhs: TranslatorError, rhs: TranslatorError) -> Bool {
        switch (lhs, rhs) {
        case (.noKey, .noKey), (.badKey, .badKey): return true
        default: return false
        }
    }
}
