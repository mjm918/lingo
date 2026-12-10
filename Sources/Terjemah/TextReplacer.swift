import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Puts new text in place of the highlighted text in another app, and takes it back.
///
/// It pastes with ⌘V, so it works in any app and browser, and the app's own ⌘Z undoes it.
/// Revert presses ⌘Z for the person: undoing a paste brings their text back with its formatting.
/// Before each key press it checks, where the app says, that the same text box is focused and
/// holds what Lingo expects, so it never pastes over or undoes anything else.
@MainActor
enum TextReplacer {
    enum Editability {
        /// The selection is in a box you can type in.
        case editable
        /// The selection is in text you can only read, like a web page.
        case readOnly
        /// The app doesn't say (some apps don't support accessibility).
        case unknown
    }

    enum PasteOutcome {
        /// The text box changed and holds the new text. `before` and `after` are its whole text.
        case done(before: String, after: String)
        /// Pasted, but the app doesn't let Lingo read the text box to check.
        case unchecked
        /// Another text box has the focus now.
        case moved
        /// The person's text isn't highlighted any more.
        case notSelected
        /// The text box didn't change.
        case didntLand
    }

    enum UndoOutcome {
        case done
        /// Another text box has the focus now.
        case moved
        /// The text box no longer holds exactly what Lingo pasted: the person changed something.
        case changed
        /// ⌘Z didn't bring the text back.
        case didntWork
    }

    private static var woken: Set<pid_t> = []

    /// Chrome and Electron apps (Slack, Discord, VS Code…) only describe their text boxes to
    /// accessibility tools when asked to. Asks once per app, then waits a moment for it.
    static func wakeAccessibility(_ app: NSRunningApplication?) async {
        guard let app, !woken.contains(app.processIdentifier) else { return }
        woken.insert(app.processIdentifier)
        let element = AXUIElementCreateApplication(app.processIdentifier)
        if AXUIElementSetAttributeValue(element, "AXManualAccessibility" as CFString, kCFBooleanTrue) == .success {
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
    }

    /// The element with the keyboard focus in `app`.
    static func focusedElement(in app: NSRunningApplication?) -> AXUIElement? {
        let root = app.map { AXUIElementCreateApplication($0.processIdentifier) } ?? AXUIElementCreateSystemWide()
        guard let value = copy(root, kAXFocusedUIElementAttribute), CFGetTypeID(value) == AXUIElementGetTypeID() else {
            return nil
        }
        return (value as! AXUIElement)
    }

    /// Whether `element` is a text box the person can type in.
    static func editability(of element: AXUIElement?) -> Editability {
        guard let element else { return .unknown }
        if settable(element, kAXValueAttribute) || settable(element, kAXSelectedTextAttribute) { return .editable }
        // Web pages: text inside a contenteditable area, like a mail or chat composer.
        if copy(element, "AXEditableAncestor") != nil { return .editable }
        return .readOnly
    }

    /// The highlighted text in `element`, or nil when the app doesn't say.
    static func selectedText(of element: AXUIElement?) -> String? {
        element.flatMap { copy($0, kAXSelectedTextAttribute) as? String }
    }

    /// What the focused text box in `app` holds, if the app says.
    static func focusedValue(in app: NSRunningApplication?) -> String? {
        focusedElement(in: app).flatMap(value)
    }

    /// Pastes `text` over the selection in `field`, which should still be `selected`.
    static func paste(_ text: String, in app: NSRunningApplication?, field: AXUIElement?, selected: String) async -> PasteOutcome {
        guard isFocused(field, in: app) else { return .moved }
        if let now = selectedText(of: field), squeezed(now) != squeezed(selected) { return .notSelected }
        let before = field.flatMap(value)

        let pasteboard = NSPasteboard.general
        let saved = SelectionReader.snapshot(pasteboard)
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        // Tells clipboard managers to skip it: it's Lingo's, not something the person copied.
        item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        pasteboard.writeObjects([item])
        let ours = pasteboard.changeCount

        await Keys.waitForModifiersReleased()
        Keys.press(kVK_ANSI_V, flags: .maskCommand)

        // Wait for the text box to change, then a little more so slow apps finish reading the clipboard.
        for _ in 0 ..< 20 {
            try? await Task.sleep(nanoseconds: 50_000_000)
            if let before, let now = field.flatMap(value), squeezed(now) != squeezed(before) { break }
        }
        try? await Task.sleep(nanoseconds: 250_000_000)
        // Put the person's clipboard back, unless they copied something new meanwhile.
        if pasteboard.changeCount == ours { SelectionReader.restore(saved, to: pasteboard) }

        // Some apps (and some web editors) don't share the text: then there's no telling.
        guard let before, !before.isEmpty, let after = field.flatMap(value), !after.isEmpty else { return .unchecked }
        let changed = squeezed(after) != squeezed(before)
        return changed && squeezed(after).contains(squeezed(text)) ? .done(before: before, after: after) : .didntLand
    }

    /// Presses ⌘Z to undo Lingo's paste: only if `field` still has the focus and holds exactly
    /// `pasted` (its whole text right after the paste). Checks that it holds `before` again after.
    static func undo(in app: NSRunningApplication?, field: AXUIElement?, pasted: String, before: String) async -> UndoOutcome {
        guard isFocused(field, in: app) else { return .moved }
        guard let now = field.flatMap(value), squeezed(now) == squeezed(pasted) else { return .changed }
        await Keys.waitForModifiersReleased()
        Keys.press(kVK_ANSI_Z, flags: .maskCommand)
        for _ in 0 ..< 16 {
            try? await Task.sleep(nanoseconds: 50_000_000)
            if let now = field.flatMap(value), squeezed(now) == squeezed(before) { return .done }
        }
        return .didntWork
    }

    // MARK: - Accessibility helpers

    /// True when `field` still has the keyboard focus in `app`. With no field to compare
    /// (the app doesn't say), there's nothing to check.
    private static func isFocused(_ field: AXUIElement?, in app: NSRunningApplication?) -> Bool {
        guard let field else { return true }
        guard let now = focusedElement(in: app) else { return false }
        return CFEqual(field, now)
    }

    private static func value(_ element: AXUIElement) -> String? {
        copy(element, kAXValueAttribute) as? String
    }

    private static func copy(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value
    }

    private static func settable(_ element: AXUIElement, _ attribute: String) -> Bool {
        var settable: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(element, attribute as CFString, &settable) == .success && settable.boolValue
    }

    /// Text with every run of spaces and line breaks made one space, for comparing what
    /// different apps report.
    static func squeezed(_ text: String) -> String {
        text.split { $0.isWhitespace }.joined(separator: " ")
    }
}

/// Key presses Lingo makes for the person (⌘C, ⌘V, ⌘Z), marked so Lingo can tell them
/// apart from real typing.
@MainActor
enum Keys {
    static let mark: Int64 = 0x4C49_4E47 // "LING"
    private static var lastPress = Date.distantPast

    static func press(_ key: Int, flags: CGEventFlags) {
        let source = CGEventSource(stateID: .combinedSessionState)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(key), keyDown: down)
            event?.flags = flags
            event?.setIntegerValueField(.eventSourceUserData, value: mark)
            event?.post(tap: .cghidEventTap)
        }
        lastPress = Date()
    }

    /// True for a key press Lingo made itself.
    static func isOurs(_ event: NSEvent) -> Bool {
        event.cgEvent?.getIntegerValueField(.eventSourceUserData) == mark || Date().timeIntervalSince(lastPress) < 0.1
    }

    /// Waits (briefly) until the shortcut's modifier keys are up, so the app sees a clean ⌘ key.
    static func waitForModifiersReleased() async {
        for _ in 0 ..< 10 {
            if NSEvent.modifierFlags.intersection([.control, .option, .shift, .command]).isEmpty { return }
            try? await Task.sleep(nanoseconds: 40_000_000)
        }
    }
}
