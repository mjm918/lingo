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
    @AppStorage("replaceSelection") private var replaceSelection = true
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
                Toggle(isOn: $replaceSelection) {
                    Text("Replace the highlighted text")
                    Text("When you rewrite or proofread text in a box you can type in. Revert in the notch puts yours back.")
                }
            } header: {
                Text("Rewrite and proofread")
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
            UpdateSection()
        }
    }
}

/// Settings › General › Updates: the switch, the version, and what the updater is doing.
private struct UpdateSection: View {
    @AppStorage("autoUpdate") private var automatic = true
    private let updater = Updater.shared

    var body: some View {
        Section {
            Toggle(isOn: $automatic) {
                Text("Update automatically")
                Text("Lingo checks GitHub for new versions and installs them while you're not using it.")
            }
            LabeledContent {
                switch updater.state {
                case .checking, .downloading, .installing:
                    ProgressView().controlSize(.small)
                case .available, .ready:
                    Button("Install and Relaunch") { Task { await updater.installNow() } }
                default:
                    Button("Check Now") { Task { await updater.check(userInitiated: true) } }
                }
            } label: {
                Text("Version \(Updater.currentVersion)")
                Text(status)
            }
        } header: {
            Text("Updates")
        } footer: {
            Link("Release notes on GitHub…", destination: Updater.releasesPage)
                .font(.callout)
        }
    }

    private var status: String {
        switch updater.state {
        case .idle: return "Not checked yet."
        case .checking: return "Checking…"
        case .upToDate: return "Lingo is up to date."
        case let .available(release): return "Version \(release.version) is available."
        case let .downloading(release): return "Downloading version \(release.version)…"
        case let .ready(release): return "Version \(release.version) is ready. It installs when you're not using Lingo."
        case let .installing(release): return "Installing version \(release.version)…"
        case let .failed(message): return message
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
                    Text("Text, rewrites, voice notes and screen")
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

private struct SpeechSettings: View {
    @AppStorage("listenToAllSound") private var listenToAllSound = false
    @State private var elevenKey = Keychain.get(Keychain.elevenLabsAccount) ?? ""
    @State private var check = KeyCheck()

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
                Text("ElevenLabs")
            } footer: {
                VStack(alignment: .trailing, spacing: 4) {
                    Text("Voice notes, videos, live subtitles and conversations are turned into text by ElevenLabs Scribe.")
                        .foregroundStyle(.secondary)
                    Link("Get an API key from ElevenLabs…", destination: URL(string: "https://elevenlabs.io/app/settings/api-keys")!)
                }
                .font(.callout)
            }

            Section {
                Toggle(isOn: $listenToAllSound) {
                    Text("Listen to all sound")
                    Text("When off, Lingo hears only the app in front.")
                }
            } header: {
                Text("Voice notes and videos")
            }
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
                row("Accessibility", detail: "To read and replace the text you highlight.", granted: hasAccessibility) {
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
                VStack(alignment: .leading, spacing: 8) {
                    if !hasAccessibility || !hasScreenRecording {
                        // After an update with a new signature, the old switch stays on but no longer counts.
                        Text("Lingo already on in System Settings but still shows Allow? This can happen after an update. In System Settings, select Lingo, remove it with the − button, then click Allow here again. After allowing screen recording, quit and reopen Lingo.")
                    }
                    Text("Lingo only hears sound while the notch shows it listening, and never saves audio. Speech goes to ElevenLabs to become text. Text on screen is read on this Mac. Only words go to Claude.")
                }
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
