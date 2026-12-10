import Carbon.HIToolbox
import SwiftUI

/// Every global shortcut, in one place: used by the hot keys, the menu, Settings and the shortcut sheet.
/// All of them are Control + Option + a key. The numbers name the hot keys, so they don't change.
enum Shortcut: Int, CaseIterable, Identifiable {
    case translateSelection = 1, rewrite = 7, proofread = 8
    case listen = 2, screenArea = 3, liveSubtitles = 4, conversation = 5, showShortcuts = 6

    var id: Int { rawValue }

    var keyCode: Int {
        switch self {
        case .translateSelection: return kVK_ANSI_T
        case .rewrite: return kVK_ANSI_R
        case .proofread: return kVK_ANSI_P
        case .listen: return kVK_ANSI_L
        case .screenArea: return kVK_ANSI_A
        case .liveSubtitles: return kVK_ANSI_S
        case .conversation: return kVK_ANSI_C
        case .showShortcuts: return kVK_ANSI_Slash
        }
    }

    /// The key as menus write it.
    var key: String {
        switch self {
        case .translateSelection: return "t"
        case .rewrite: return "r"
        case .proofread: return "p"
        case .listen: return "l"
        case .screenArea: return "a"
        case .liveSubtitles: return "s"
        case .conversation: return "c"
        case .showShortcuts: return "/"
        }
    }

    var display: String { "⌃⌥" + key.uppercased() }

    var title: String {
        switch self {
        case .translateSelection: return "Translate selected text"
        case .rewrite: return "Rewrite selected text"
        case .proofread: return "Proofread selected text"
        case .listen: return "Listen to a voice note or video"
        case .screenArea: return "Translate text on screen"
        case .liveSubtitles: return "Live subtitles"
        case .conversation: return "Conversation"
        case .showShortcuts: return "Show these shortcuts"
        }
    }

    /// The name under its button in the hover menu.
    var shortTitle: String {
        switch self {
        case .translateSelection: return "Translate"
        case .rewrite: return "Rewrite"
        case .proofread: return "Proofread"
        case .listen: return "Listen"
        case .screenArea: return "Screen"
        case .liveSubtitles: return "Subtitles"
        case .conversation: return "Conversation"
        case .showShortcuts: return "Shortcuts"
        }
    }

    var detail: String {
        switch self {
        case .translateSelection: return "Highlight text in any app first."
        case .rewrite: return "Pick a style: email, chat, formal and more."
        case .proofread: return "Fixes spelling and grammar, nothing else."
        case .listen: return "Press, play it, then press again."
        case .screenArea: return "Drag a box over text, like a photo or a caption."
        case .liveSubtitles: return "Subtitles for the app in front, as it plays. Press again to stop."
        case .conversation: return "Meetings or in person. Press to open, start, stop and close."
        case .showShortcuts: return "Opens this list."
        }
    }

    var symbol: String {
        switch self {
        case .translateSelection: return "text.cursor"
        case .rewrite: return "pencil.line"
        case .proofread: return "text.badge.checkmark"
        case .listen: return "waveform"
        case .screenArea: return "viewfinder"
        case .liveSubtitles: return "captions.bubble"
        case .conversation: return "person.2.wave.2"
        case .showShortcuts: return "keyboard"
        }
    }
}

// MARK: - Shortcut list

struct ShortcutsList: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(spacing: 4) {
                ForEach(Shortcut.allCases) { shortcut in
                    row(shortcut)
                }
            }
            HStack(spacing: 6) {
                KeyCap("esc")
                Text("closes a result.")
                Spacer()
                Text("Hover the notch for buttons.")
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
    }

    private func row(_ shortcut: Shortcut) -> some View {
        HStack(spacing: 12) {
            Image(systemName: shortcut.symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.accent.opacity(0.14)))
            VStack(alignment: .leading, spacing: 1) {
                Text(shortcut.title)
                    .font(.headline)
                Text(shortcut.detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            HStack(spacing: 4) {
                KeyCap("⌃")
                KeyCap("⌥")
                KeyCap(shortcut.key.uppercased())
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white.opacity(0.05)))
    }
}

struct KeyCap: View {
    let label: String

    init(_ label: String) { self.label = label }

    var body: some View {
        Text(label)
            .font(.callout.weight(.medium))
            .foregroundStyle(.primary)
            .frame(minWidth: 24, minHeight: 24)
            .padding(.horizontal, label.count > 1 ? 6 : 0)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(.white.opacity(0.12))
                    .shadow(color: .black.opacity(0.35), radius: 0, y: 1)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(.white.opacity(0.18), lineWidth: 0.5)
            )
    }
}
