import AppKit
import ApplicationServices
import Carbon.HIToolbox
import ScreenCaptureKit

/// Reads the text the person highlighted in whatever app is in front.
@MainActor
enum SelectionReader {
    /// `app` is the app the text was highlighted in (the one in front, or the last one used).
    static func selectedText(in app: NSRunningApplication?) async -> String? {
        if let app, let text = accessibilitySelection(in: AXUIElementCreateApplication(app.processIdentifier)),
           !text.trimmed.isEmpty {
            return text
        }
        if let text = accessibilitySelection(in: AXUIElementCreateSystemWide()), !text.trimmed.isEmpty {
            return text
        }
        // Cmd+C goes to whichever app has the keyboard. If that is Lingo (Settings was open,
        // say), hand the keyboard back to the app first.
        if let app, NSWorkspace.shared.frontmostApplication?.processIdentifier != app.processIdentifier
            || NSApp.keyWindow != nil {
            app.activate()
            for _ in 0 ..< 10 where NSWorkspace.shared.frontmostApplication?.processIdentifier != app.processIdentifier {
                try? await Task.sleep(nanoseconds: 30_000_000)
            }
            try? await Task.sleep(nanoseconds: 80_000_000)
        }
        return await copyWithKeyboard()
    }

    /// Self-test: tries each way of reading the selection on its own, and the permissions they need.
    static func diagnose(_ app: NSRunningApplication?) async -> String {
        func show(_ text: String?) -> String { text.map { "\"\($0.prefix(50))\"" } ?? "nothing" }
        let sandboxed = ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil
        let shareable = (try? await SCShareableContent.current) != nil
        var report = "sandboxed=\(sandboxed) app=\(app?.localizedName ?? "none")\n"
        report += "accessibility=\(AXIsProcessTrusted()) postEvents=\(CGPreflightPostEventAccess()) "
        report += "screenRecording=\(CGPreflightScreenCaptureAccess()) shareableContent=\(shareable) claudeKey=\(Keychain.claudeKey != nil)\n"
        report += "AX app: \(show(app.flatMap { accessibilitySelection(in: AXUIElementCreateApplication($0.processIdentifier)) }))\n"
        report += "AX system: \(show(accessibilitySelection(in: AXUIElementCreateSystemWide())))\n"
        report += "Cmd+C: \(show(await copyWithKeyboard()))\n"
        return report
    }

    /// Asks the focused control for its selected text. Works in most native apps.
    private static func accessibilitySelection(in root: AXUIElement) -> String? {
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(root, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        let element = focused as! AXUIElement
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &value) == .success else {
            return nil
        }
        return value as? String
    }

    /// Fallback for apps that don't expose the selection (web views, Electron apps):
    /// press Cmd+C for the person, read the clipboard, then put the old clipboard back.
    private static func copyWithKeyboard() async -> String? {
        let pasteboard = NSPasteboard.general
        let saved = snapshot(pasteboard)
        let before = pasteboard.changeCount

        // Wait (briefly) until the shortcut's modifier keys are released, so the app sees a clean Cmd+C.
        for _ in 0 ..< 10 {
            if NSEvent.modifierFlags.intersection([.control, .option, .shift, .command]).isEmpty { break }
            try? await Task.sleep(nanoseconds: 40_000_000)
        }
        pressCommandC()

        var text: String?
        for _ in 0 ..< 15 {
            try? await Task.sleep(nanoseconds: 40_000_000)
            if pasteboard.changeCount != before {
                text = pasteboard.string(forType: .string)
                break
            }
        }
        if pasteboard.changeCount != before { restore(saved, to: pasteboard) }
        return text
    }

    private static func pressCommandC() {
        let source = CGEventSource(stateID: .combinedSessionState)
        let key = CGKeyCode(kVK_ANSI_C)
        let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }

    private static func snapshot(_ pasteboard: NSPasteboard) -> [[NSPasteboard.PasteboardType: Data]] {
        (pasteboard.pasteboardItems ?? []).map { item in
            var entry: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) { entry[type] = data }
            }
            return entry
        }
    }

    private static func restore(_ items: [[NSPasteboard.PasteboardType: Data]], to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        let restored = items.map { entry -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in entry { item.setData(data, forType: type) }
            return item
        }
        if !restored.isEmpty { pasteboard.writeObjects(restored) }
    }
}
