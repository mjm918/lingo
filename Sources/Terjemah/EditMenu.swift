import AppKit

/// The Edit menu. Lingo lives in the menu bar, so nobody sees this menu, but macOS sends
/// ⌘V, ⌘C, ⌘X, ⌘A and ⌘Z to text boxes only through it. Without it, an API key can't be
/// pasted into Settings with the keyboard.
@MainActor
enum EditMenu {
    static func install() {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        let main = NSMenu()
        // macOS takes the first item as the app's own menu.
        main.addItem(withTitle: "Lingo", action: nil, keyEquivalent: "").submenu = NSMenu(title: "Lingo")
        main.addItem(withTitle: "Edit", action: nil, keyEquivalent: "").submenu = edit
        NSApp.mainMenu = main
    }
}
