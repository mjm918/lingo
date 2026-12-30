import AppKit
import Carbon.HIToolbox

/// Owns the menu bar icon, its menu and the global shortcut keys.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let coordinator = Coordinator()
    private let hotKeys = HotKeyCenter()

    func applicationDidFinishLaunching(_ notification: Notification) {
        EditMenu.install()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.toolTip = "Lingo"
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        refreshIcon()

        coordinator.onStateChange = { [weak self] in self?.refreshIcon() }
        FrontAppTracker.shared.start()
        registerHotKeys()

        // Voice notes used an on-device Whisper model before; free its space (about 630 MB,
        // plus Core ML's compiled copies, which grew to several GB).
        Task.detached(priority: .utility) { AppDelegate.removeOldSpeechModel() }
        // Same for reading text on screen (⌃⌥A).
        Task.detached(priority: .utility) { ScreenTextReader.warmUp() }

        let args = CommandLine.arguments
        if let index = args.firstIndex(of: "--hover-test"), index + 1 < args.count {
            let file = URL(fileURLWithPath: args[index + 1])
            Task {
                let report = await coordinator.hoverTest()
                try? report.write(to: file, atomically: true, encoding: .utf8)
                NSApp.terminate(nil)
            }
            return
        }
        if let index = args.firstIndex(of: "--language-test"), index + 1 < args.count {
            let file = URL(fileURLWithPath: args[index + 1])
            Task {
                let report = await coordinator.languageTest()
                try? report.write(to: file, atomically: true, encoding: .utf8)
                NSApp.terminate(nil)
            }
            return
        }
        if let index = args.firstIndex(of: "--rewrite-test"), index + 1 < args.count {
            let file = URL(fileURLWithPath: args[index + 1])
            Task {
                let report = await coordinator.rewriteTest()
                try? report.write(to: file, atomically: true, encoding: .utf8)
                NSApp.terminate(nil)
            }
            return
        }
        if let index = args.firstIndex(of: "--selection-test"), index + 1 < args.count {
            let file = URL(fileURLWithPath: args[index + 1])
            Task {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                let report = await SelectionReader.diagnose(NSWorkspace.shared.frontmostApplication)
                try? report.write(to: file, atomically: true, encoding: .utf8)
                NSApp.terminate(nil)
            }
            return
        }
        if let index = args.firstIndex(of: "--conversation-language-test"), index + 1 < args.count {
            let file = URL(fileURLWithPath: args[index + 1])
            Task {
                let report = await coordinator.conversationLanguageTest(picture: file.appendingPathExtension("png"))
                try? report.write(to: file, atomically: true, encoding: .utf8)
                NSApp.terminate(nil)
            }
            return
        }
        if let index = args.firstIndex(of: "--update-test"), index + 1 < args.count {
            // Checks, downloads and verifies the newest release, without installing it.
            let file = URL(fileURLWithPath: args[index + 1])
            Task {
                await Updater.shared.check(userInitiated: true)
                if case let .available(release) = Updater.shared.state {
                    await Updater.shared.prepare(release, installWhenIdle: false)
                }
                let report = "this copy: \(Updater.currentVersion)\nstate: \(Updater.shared.state)\n"
                try? report.write(to: file, atomically: true, encoding: .utf8)
                NSApp.terminate(nil)
            }
            return
        }
        if args.contains("--update-now") {
            Task { await Updater.shared.installNow() }
            return
        }
        if let index = args.firstIndex(of: "--screen-test"), index + 1 < args.count {
            let file = URL(fileURLWithPath: args[index + 1])
            Task {
                let report = await coordinator.screenTest()
                try? report.write(to: file, atomically: true, encoding: .utf8)
                NSApp.terminate(nil)
            }
            return
        }
        if let index = args.firstIndex(of: "--settings-snapshots"), index + 1 < args.count {
            Task {
                await SettingsWindowController.shared.snapshots(to: URL(fileURLWithPath: args[index + 1]))
                NSApp.terminate(nil)
            }
            return
        }
        if let index = args.firstIndex(of: "--snapshots"), index + 1 < args.count {
            coordinator.showDemo(snapshotsTo: URL(fileURLWithPath: args[index + 1]))
        } else if args.contains("--demo") {
            coordinator.showDemo()
        } else if Keychain.claudeKey == nil {
            SettingsWindowController.shared.show(.translation)
        } else if !UserDefaults.standard.bool(forKey: "shortcutsShownOnce") {
            UserDefaults.standard.set(true, forKey: "shortcutsShownOnce")
            coordinator.toggleShortcuts()
        }
        if !args.contains("--demo"), !args.contains("--snapshots") {
            Updater.shared.isBusy = { [weak self] in self?.coordinator.isBusy ?? true }
            Updater.shared.start()
        }
    }

    // MARK: - Shortcut keys (Control + Option + key)

    private func registerHotKeys() {
        for shortcut in Shortcut.allCases {
            hotKeys.register(keyCode: shortcut.keyCode, modifiers: controlKey | optionKey, id: UInt32(shortcut.rawValue)) { [weak self] in
                self?.coordinator.run(shortcut)
            }
        }
    }

    // MARK: - Menu bar icon

    private func refreshIcon() {
        guard let button = statusItem.button else { return }
        let name: String
        if coordinator.isConversing {
            name = "person.2.wave.2.fill"
        } else if coordinator.isLive {
            name = "captions.bubble.fill"
        } else if coordinator.isListening {
            name = "waveform.circle.fill"
        } else {
            name = "character.bubble"
        }
        let active = coordinator.isConversing || coordinator.isLive || coordinator.isListening
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "Lingo")
        image?.isTemplate = true
        button.image = image
        button.contentTintColor = active ? .systemRed : nil
    }

    // MARK: - Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let ctrlOpt: NSEvent.ModifierFlags = [.control, .option]

        let header = NSMenuItem(title: "Lingo  ·  into \(Preferences.targetLanguage)", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        for shortcut in Shortcut.allCases {
            if shortcut == .showShortcuts { menu.addItem(.separator()) }
            let item = ClosureMenuItem(menuTitle(for: shortcut), key: shortcut.key, modifiers: ctrlOpt) { [weak self] in
                self?.coordinator.run(shortcut)
            }
            item.image = NSImage(systemSymbolName: shortcut.symbol, accessibilityDescription: nil)
            menu.addItem(item)
        }

        let recent = coordinator.history
        if !recent.isEmpty {
            menu.addItem(.separator())
            let label = NSMenuItem(title: "Recent", action: nil, keyEquivalent: "")
            label.isEnabled = false
            menu.addItem(label)
            for item in recent.prefix(6) {
                let text = (item.translation ?? "").replacingOccurrences(of: "\n", with: " ")
                let short = text.count > 48 ? String(text.prefix(48)) + "…" : text
                menu.addItem(ClosureMenuItem("\(item.title): \(short)") { [weak self] in
                    self?.coordinator.reopen(item)
                })
            }
            menu.addItem(ClosureMenuItem("Clear Recent") { [weak self] in
                self?.coordinator.clearHistory()
            })
        }

        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem("Check for Updates…") {
            SettingsWindowController.shared.show(.general)
            Task { await Updater.shared.check(userInitiated: true) }
        })
        menu.addItem(ClosureMenuItem("Settings…", key: ",", modifiers: .command) {
            SettingsWindowController.shared.show()
        })
        menu.addItem(ClosureMenuItem("Quit Lingo", key: "q", modifiers: .command) {
            NSApp.terminate(nil)
        })
    }

    private func menuTitle(for shortcut: Shortcut) -> String {
        switch shortcut {
        case .listen where coordinator.isListening: return "Stop listening"
        case .liveSubtitles where coordinator.isLive: return "Stop live subtitles"
        case .conversation where coordinator.isConversing: return "Stop conversation"
        case .conversation: return "Conversation…"
        case .showShortcuts: return "Keyboard shortcuts…"
        default: return shortcut.title
        }
    }

    /// Deletes the on-device Whisper model older versions downloaded, and Core ML's compiled copies of it.
    nonisolated static func removeOldSpeechModel() {
        let files = FileManager.default
        let support = files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let caches = files.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        for folder in [
            support.appendingPathComponent("Terjemah/Models"),
            caches.appendingPathComponent("app.terjemah.mac/com.apple.e5rt.e5bundlecache"),
        ] where files.fileExists(atPath: folder.path) {
            try? files.removeItem(at: folder)
        }
    }
}

/// A menu item that runs a closure.
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, key: String = "", modifiers: NSEvent.ModifierFlags = [], handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: key)
        keyEquivalentModifierMask = modifiers
        target = self
    }

    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func fire() { handler() }
}

/// Remembers the last app the person used, so "listen" knows which app to hear.
@MainActor
final class FrontAppTracker {
    static let shared = FrontAppTracker()
    private(set) var lastApp: NSRunningApplication?

    func start() {
        lastApp = current()
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.processIdentifier != getpid() else { return }
            MainActor.assumeIsolated { FrontAppTracker.shared.lastApp = app }
        }
    }

    /// The app in front, or the last one if Lingo itself is in front.
    var target: NSRunningApplication? { current() ?? lastApp }

    private func current() -> NSRunningApplication? {
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid() else { return nil }
        return app
    }
}
