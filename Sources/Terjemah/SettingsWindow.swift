import AppKit
import Observation
import ServiceManagement
import SwiftUI

/// The Settings panes, in toolbar order.
enum SettingsPane: Int, CaseIterable {
    case general, translation, speech, shortcuts, permissions

    var title: String {
        switch self {
        case .general: return "General"
        case .translation: return "Translation"
        case .speech: return "Speech"
        case .shortcuts: return "Shortcuts"
        case .permissions: return "Permissions"
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .translation: return "character.bubble"
        case .speech: return "waveform"
        case .shortcuts: return "keyboard"
        case .permissions: return "hand.raised"
        }
    }

    @MainActor
    var view: AnyView {
        let pane: AnyView
        switch self {
        case .general: pane = AnyView(GeneralSettings())
        case .translation: pane = AnyView(TranslationSettings())
        case .speech: pane = AnyView(SpeechSettings())
        case .shortcuts: pane = AnyView(ShortcutSettings())
        case .permissions: pane = AnyView(PermissionSettings())
        }
        return AnyView(
            pane
                .formStyle(.grouped)
                .scrollDisabled(true)
                .frame(width: 500)
                .fixedSize(horizontal: false, vertical: true)
        )
    }
}

/// Settings the macOS way, like Safari or Mail: a window with a toolbar of panes.
/// The window takes the name of the open pane, and every change takes effect at once.
@MainActor
final class SettingsWindowController {
    static let shared = SettingsWindowController()
    private var window: NSWindow?
    private var tabs: NSTabViewController?

    func show(_ pane: SettingsPane? = nil) {
        if window == nil {
            let tabs = NSTabViewController()
            tabs.tabStyle = .toolbar
            for pane in SettingsPane.allCases {
                let controller = NSHostingController(rootView: pane.view)
                controller.sizingOptions = [.preferredContentSize]
                controller.title = pane.title
                let item = NSTabViewItem(viewController: controller)
                item.label = pane.title
                item.image = NSImage(systemSymbolName: pane.symbol, accessibilityDescription: pane.title)
                tabs.addTabViewItem(item)
            }
            let window = NSWindow(contentViewController: tabs)
            window.styleMask = [.titled, .closable]
            window.toolbarStyle = .preference
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
            self.tabs = tabs
        }
        if let pane { tabs?.selectedTabViewItemIndex = pane.rawValue }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    /// For checking the design: opens each pane and saves a picture of the window.
    func snapshots(to directory: URL) async {
        for pane in SettingsPane.allCases {
            show(pane)
            try? await Task.sleep(nanoseconds: 700_000_000)
            if let window {
                await WindowPicture.save(window, to: directory.appendingPathComponent("settings-\(pane.rawValue)-\(pane.title).png"))
            }
        }
        window?.close()
    }
}

// MARK: - General

private struct GeneralSettings: View {
    @AppStorage("targetLanguage") private var target = "English"
    @State private var openAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        Form {
            Section {
                TextField(text: $target, prompt: Text("English")) {
                    Text("Translate into")
                    Text("Any language.")
                }
            }
            Section {
                Toggle(isOn: $openAtLogin) {
                    Text("Open at login")
                    Text("Keeps Lingo in the menu bar and the notch, ready for its shortcut keys.")
                }
                .onChange(of: openAtLogin) { _, enabled in
                    do {
                        if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                    } catch {
                        openAtLogin = SMAppService.mainApp.status == .enabled
                    }
                }
            }
        }
    }
}

// MARK: - Translation (Claude)

private struct TranslationSettings: View {
    @AppStorage("claudeModel") private var model = Preferences.defaultModel
    @AppStorage("liveModel") private var liveModel = Preferences.defaultLiveModel
    @State private var apiKey = Keychain.get(Keychain.claudeAccount) ?? ""
    @State private var check = KeyCheck()

    var body: some View {
        Form {
            Section {
                SecureField("API key", text: $apiKey, prompt: Text("sk-ant-…"))
                    .onChange(of: apiKey) { _, key in
                        Keychain.set(key.trimmed, for: Keychain.claudeAccount)
                        check.reset()
                    }
                KeyCheckRow(check: check, hasKey: !apiKey.trimmed.isEmpty) {
                    do {
                        let result = try await ClaudeTranslator.shared.translate("Selamat pagi, apa khabar?", kind: .text)
                        return .works("“\(result.translation)”")
                    } catch {
                        return .failed(error.localizedDescription)
                    }
                }
            } header: {
                Text("Claude")
            } footer: {
                Link("Get an API key from the Claude Console…", destination: URL(string: "https://console.anthropic.com/settings/keys")!)
                    .font(.callout)
            }

            Section("Models") {
                Picker(selection: $model) {
                    Text("Claude Opus 5.5").tag("claude-opus-5-5")
                    Text("Claude Sonnet 5.5").tag("claude-sonnet-5-5")
                    Text("Claude Haiku 5.5").tag("claude-haiku-5-5")
                } label: {
                    Text("Text, voice notes and screen")
                    Text("Opus gives the best translations.")
                }
                Picker(selection: $liveModel) {
                    Text("Claude Opus 5.5").tag("claude-opus-5-5")
                    Text("Claude Sonnet 5.5").tag("claude-sonnet-5-5")
                    Text("Claude Haiku 5.5").tag("claude-haiku-5-5")
                } label: {
                    Text("Live subtitles and conversations")
                    Text("Haiku is the fastest, so lines keep up with the speaker.")
                }
            }
        }
    }
}

// MARK: - Speech

/// Download state of the on-device speech model.
@Observable @MainActor
final class SpeechModelStatus {
    var isReady = SpeechTranscriber.isDownloaded
    var progress: Double?
    var error: String?

    func download() {
        guard progress == nil else { return }
        progress = 0
        error = nil
        Task {
            do {
                try await SpeechTranscriber.shared.prepare { fraction in
                    Task { @MainActor in self.progress = fraction }
                }
                isReady = true
            } catch {
                self.error = error.localizedDescription
            }
            progress = nil
        }
    }
}

private struct SpeechSettings: View {
    @AppStorage("listenToAllSound") private var listenToAllSound = false
    @State private var elevenKey = Keychain.get(Keychain.elevenLabsAccount) ?? ""
    @State private var check = KeyCheck()
    @State private var speech = SpeechModelStatus()

    var body: some View {
        Form {
            Section {
                SecureField("API key", text: $elevenKey, prompt: Text("Paste your ElevenLabs key"))
                    .onChange(of: elevenKey) { _, key in
                        Keychain.set(key.trimmed, for: Keychain.elevenLabsAccount)
                        check.reset()
                    }
                KeyCheckRow(check: check, hasKey: !elevenKey.trimmed.isEmpty) {
                    if let problem = await ElevenLabsRealtime.check(apiKey: elevenKey.trimmed) {
                        return .failed(problem)
                    }
                    return .works("Connected to ElevenLabs")
                }
            } header: {
                Text("Live subtitles and conversations")
            } footer: {
                VStack(alignment: .trailing, spacing: 4) {
                    Text("Speech is turned into text by ElevenLabs Scribe, online.")
                        .foregroundStyle(.secondary)
                    Link("Get an API key from ElevenLabs…", destination: URL(string: "https://elevenlabs.io/app/settings/api-keys")!)
                }
                .font(.callout)
            }

            Section {
                LabeledContent {
                    if speech.isReady {
                        Text("Downloaded")
                    } else if let progress = speech.progress {
                        HStack(spacing: 8) {
                            ProgressView(value: progress).frame(width: 110)
                            Text("\(Int(progress * 100))%").monospacedDigit()
                        }
                    } else {
                        Button("Download (630 MB)") { speech.download() }
                    }
                } label: {
                    Text("Speech model")
                    Text("Whisper large-v3 turbo. Runs on this Mac; nothing is sent.")
                }
                if let error = speech.error {
                    Text(error).foregroundStyle(.red)
                }
                Toggle(isOn: $listenToAllSound) {
                    Text("Listen to all sound")
                    Text("When off, Lingo hears only the app in front.")
                }
            } header: {
                Text("Voice notes and videos")
            }
        }
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in
            speech.isReady = speech.isReady || SpeechTranscriber.isDownloaded
        }
    }
}

// MARK: - Shortcuts

private struct ShortcutSettings: View {
    var body: some View {
        Form {
            Section {
                ForEach(Shortcut.allCases) { shortcut in
                    LabeledContent {
                        Text(shortcut.display)
                    } label: {
                        Text(shortcut.title)
                        Text(shortcut.detail)
                    }
                }
            } footer: {
                Text("These work in every app. Esc closes a result.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Permissions

private struct PermissionSettings: View {
    @State private var hasAccessibility = Permissions.hasAccessibility
    @State private var hasScreenRecording = Permissions.hasScreenRecording
    @State private var hasMicrophone = Permissions.hasMicrophone

    var body: some View {
        Form {
            Section {
                row("Accessibility", detail: "To read the text you highlight.", granted: hasAccessibility) {
                    Permissions.promptAccessibility()
                    Permissions.open(.accessibility)
                }
                row("Screen & System Audio Recording", detail: "To hear an app's sound and read text on screen.", granted: hasScreenRecording) {
                    Permissions.requestScreenRecording()
                    Permissions.open(.screenRecording)
                }
                row("Microphone", detail: "To hear you and the people around you in conversations.", granted: hasMicrophone) {
                    Task {
                        if await !Permissions.requestMicrophone() { Permissions.open(.microphone) }
                        hasMicrophone = Permissions.hasMicrophone
                    }
                }
            } footer: {
                Text("Lingo only hears sound while the notch shows it listening, and never saves audio. Voice notes and screen text are read on this Mac. Live subtitles and conversations send sound to ElevenLabs. Only words go to Claude.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in
            hasAccessibility = Permissions.hasAccessibility
            hasScreenRecording = Permissions.hasScreenRecording
            hasMicrophone = Permissions.hasMicrophone
        }
    }

    private func row(_ title: String, detail: String, granted: Bool, allow: @escaping () -> Void) -> some View {
        LabeledContent {
            if granted {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text("Allowed")
                }
            } else {
                Button("Allow…", action: allow)
            }
        } label: {
            Text(title)
            Text(detail)
        }
    }
}

// MARK: - Checking an API key

@Observable @MainActor
final class KeyCheck {
    enum Result {
        case works(String)
        case failed(String)
    }

    var running = false
    var result: Result?

    func reset() {
        result = nil
    }

    func run(_ work: @escaping @MainActor () async -> Result) {
        guard !running else { return }
        running = true
        result = nil
        Task {
            result = await work()
            running = false
        }
    }
}

/// "Status  ✓ Works  [Check Key]": a row under a key field.
private struct KeyCheckRow: View {
    let check: KeyCheck
    let hasKey: Bool
    let work: @MainActor () async -> KeyCheck.Result

    var body: some View {
        LabeledContent("Status") {
            HStack(spacing: 8) {
                if check.running {
                    ProgressView().controlSize(.small)
                } else {
                    status
                }
                Button("Check Key") { check.run(work) }
                    .disabled(!hasKey || check.running)
            }
        }
    }

    @ViewBuilder
    private var status: some View {
        switch check.result {
        case let .works(detail):
            HStack(spacing: 4) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text("Works")
            }
            .help(detail)
        case let .failed(problem):
            HStack(spacing: 4) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(problem).lineLimit(1).truncationMode(.tail)
            }
            .help(problem)
        case nil:
            Text(hasKey ? "Not checked" : "No key").foregroundStyle(.secondary)
        }
    }
}
