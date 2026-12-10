import AppKit
import Observation
import SwiftUI

/// A way to rewrite text: proofreading, or a style like Email or Chat.
struct RewriteStyle: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    /// What Claude is told about the style. Empty for proofreading.
    let instruction: String

    var isProofread: Bool { id == "proofread" }
    var isCustom: Bool { id == "custom" }

    static let proofread = RewriteStyle(id: "proofread", title: "Proofread", instruction: "")

    /// The buttons on the rewrite card, in order. "Custom…" comes after them.
    static let presets: [RewriteStyle] = [
        proofread,
        RewriteStyle(
            id: "email", title: "Email",
            instruction: "An email. Clear, polite and well organised. Add a greeting and a sign-off only if the text is a whole message, and don't make up names for them."
        ),
        RewriteStyle(
            id: "chat", title: "Chat",
            instruction: "A chat message. Short and natural, like texting someone you know. No formal greeting or sign-off."
        ),
        RewriteStyle(
            id: "workchat", title: "Work Chat",
            instruction: "A chat message to people at work. Short, clear and friendly, and it gets to the point."
        ),
        RewriteStyle(
            id: "formal", title: "Formal",
            instruction: "Formal and professional. Polished and respectful, no slang."
        ),
        RewriteStyle(
            id: "friendly", title: "Friendly",
            instruction: "Warm and friendly, kind without overdoing it."
        ),
        RewriteStyle(
            id: "casual", title: "Casual",
            instruction: "Relaxed and casual, the way people talk."
        ),
        RewriteStyle(
            id: "shorter", title: "Shorter",
            instruction: "Shorter. Keep every point and cut the extra words."
        ),
        RewriteStyle(
            id: "kinky", title: "Kinky",
            instruction: "Flirty and a little kinky, for a partner. Playful, teasing and confident. Suggestive is fine; keep it between two consenting adults and not graphic."
        ),
    ]

    /// A style the person describes in their own words.
    static func custom(_ description: String) -> RewriteStyle {
        RewriteStyle(id: "custom", title: description, instruction: description)
    }
}

/// One rewrite card: the text the person highlighted, the style they picked, and where the
/// text box in the other app is at (their text, or Lingo's text pasted over it).
@Observable @MainActor
final class RewriteModel: Identifiable {
    enum Phase {
        case choosing
        case working(String)
        case done
        case failed(String, ErrorAction?)
    }

    /// What the text box in the other app holds now.
    enum Place: Equatable {
        /// The person's own text, still highlighted.
        case original
        /// Lingo's text, pasted over theirs. ⌘Z in that app brings theirs back.
        case replaced
        /// Lingo can't be sure any more, so it only offers Copy.
        case unknown
    }

    let id = UUID()
    let original: String
    let app: NSRunningApplication?
    let appName: String
    let editability: TextReplacer.Editability
    var phase: Phase = .choosing
    var style: RewriteStyle?
    var result: String?
    var place: Place = .original
    /// The text box the selection was in, when the app says. Lingo only pastes or undoes while it has the focus.
    @ObservationIgnored var field: AXUIElement?
    /// The text box's whole text just before and just after Lingo's last paste, so Revert can
    /// check nothing else changed and that ⌘Z worked.
    @ObservationIgnored var beforePaste: String?
    @ObservationIgnored var afterPaste: String?
    /// A line under the result: "Replaced in Notes.", "No mistakes found." and so on.
    var note: String?
    var copied = false
    /// True while Lingo pastes or presses ⌘Z in the other app.
    var placing = false
    /// True while the person types their own style in the notch.
    var typing = false
    var custom = UserDefaults.standard.string(forKey: "customRewriteStyle") ?? ""

    init(original: String, app: NSRunningApplication?, field: AXUIElement? = nil,
         editability: TextReplacer.Editability, appName: String? = nil) {
        self.original = original
        self.app = app
        self.field = field
        self.appName = appName ?? app?.localizedName ?? "the app"
        self.editability = editability
    }

    var isWorking: Bool {
        if case .working = phase { return true }
        return false
    }

    /// The text Claude works on. The spaces and line breaks around it stay as they were.
    var core: String { original.trimmed }
    var leading: String { String(original.prefix { $0.isWhitespace }) }
    var trailing: String { String(original.reversed().prefix { $0.isWhitespace }.reversed()) }

    var wordCount: Int { original.split { $0.isWhitespace }.count }

    /// The proofread text with the words that changed in the accent colour.
    static func marked(_ new: String, against old: String) -> AttributedString {
        let oldWords = old.split { $0.isWhitespace }.map(String.init)
        let pieces = runs(of: new)
        let newWords = pieces.filter { !$0.space }.map(\.text)
        var changed = Set<Int>()
        for change in newWords.difference(from: oldWords) {
            if case let .insert(offset, _, _) = change { changed.insert(offset) }
        }
        var text = AttributedString()
        var index = 0
        for piece in pieces {
            var part = AttributedString(piece.text)
            if !piece.space {
                if changed.contains(index) { part.foregroundColor = .accentColor }
                index += 1
            }
            text += part
        }
        return text
    }

    /// Splits text into words and the spaces between them, keeping both.
    private static func runs(of text: String) -> [(text: String, space: Bool)] {
        var result: [(text: String, space: Bool)] = []
        var current = ""
        var inSpace = false
        for character in text {
            if !current.isEmpty, character.isWhitespace != inSpace {
                result.append((current, inSpace))
                current = ""
            }
            inSpace = character.isWhitespace
            current.append(character)
        }
        if !current.isEmpty { result.append((current, inSpace)) }
        return result
    }
}
