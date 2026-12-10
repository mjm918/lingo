import AppKit
import SwiftUI

// MARK: - Look

enum Theme {
    /// The accent colour picked in System Settings › Appearance.
    static let accent = Color.accentColor
    /// The gray of a standard macOS button in dark mode.
    static let control = Color.white.opacity(0.3)
    static let controlHover = Color.white.opacity(0.42)
    static let card = Color.white.opacity(0.05)
    static let well = Color.white.opacity(0.07)
}

/// A full-width action button: filled with the system accent for the main action,
/// gray for the others, red to stop.
struct NotchActionButton: View {
    let title: String
    var symbol: String?
    var kind: MacButtonStyle.Kind = .secondary
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            if let symbol {
                Label(title, systemImage: symbol)
            } else {
                Text(title)
            }
        }
        .buttonStyle(MacButtonStyle(kind: kind))
    }
}

/// A round icon button for the strip beside the notch.
struct NotchIconButton: View {
    let symbol: String
    var tint: Color?
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
        }
        .buttonStyle(MacIconButtonStyle(tint: tint))
        .help(help)
    }
}

// macOS grays out its own buttons in windows that don't have keyboard focus, and the notch
// never takes focus (so it can't steal your selection). These two styles draw buttons the way
// macOS draws a standard push button in a focused window: same height, corners, font and colours.

struct MacButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, stop }
    var kind: Kind

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        configuration.label
            .font(.body)
            .foregroundStyle(kind == .secondary ? Color.primary : Color.white)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .frame(height: 28)
            .background(shape.fill(fill))
            .overlay(shape.fill(.black.opacity(configuration.isPressed ? 0.2 : 0)))
            .contentShape(shape)
    }

    private var fill: Color {
        switch kind {
        case .primary: return .accentColor
        case .secondary: return Theme.control
        case .stop: return .red
        }
    }
}

struct MacIconButtonStyle: ButtonStyle {
    var tint: Color?

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.semibold))
            .foregroundStyle(tint ?? Color.primary)
            .frame(width: 24, height: 24)
            .background(Circle().fill(Theme.control))
            .overlay(Circle().fill(.black.opacity(configuration.isPressed ? 0.2 : 0)))
            .contentShape(Circle())
    }
}

struct PulsingDot: View {
    var color: Color = .red
    var pulsing = true

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 7, height: 7)
            .phaseAnimator([1.0, 0.35]) { dot, phase in
                dot.opacity(pulsing ? phase : 1)
            } animation: { _ in .easeInOut(duration: 0.7) }
    }
}

/// The strip level with the notch. The middle is hidden by the camera, so things go on either side.
struct TopBand<Left: View, Right: View>: View {
    let notch: CGSize
    @ViewBuilder let left: Left
    @ViewBuilder let right: Right

    var body: some View {
        HStack(spacing: 0) {
            left.frame(maxWidth: .infinity, alignment: .leading)
            Color.clear.frame(width: notch.width + 8)
            right.frame(maxWidth: .infinity, alignment: .trailing)
        }
        .frame(height: notch.height)
        .lineLimit(1)
    }
}

/// The small island: a little content either side of the notch.
struct Wings<Left: View, Right: View>: View {
    let notch: CGSize
    var wing: CGFloat = 64
    @ViewBuilder let left: Left
    @ViewBuilder let right: Right

    var body: some View {
        HStack(spacing: 0) {
            left.frame(width: wing, alignment: .leading).padding(.leading, 10)
            Color.clear.frame(width: notch.width)
            right.frame(width: wing, alignment: .trailing).padding(.trailing, 10)
        }
        .frame(height: notch.height)
        .lineLimit(1)
    }
}

// MARK: - Root

struct NotchRootView: View {
    let model: NotchModel

    var body: some View {
        let face = model.face
        let ears: CGFloat = face.isExpanded ? 12 : 6
        let bottom: CGFloat = face.isExpanded ? 26 : 10
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                NotchFaceView(model: model, face: face)
                    .id(face.key)
                    .transition(.asymmetric(
                        insertion: .opacity.animation(.easeOut(duration: 0.22).delay(0.06))
                            .combined(with: .scale(scale: 0.96, anchor: .top)),
                        removal: .opacity.animation(.easeIn(duration: 0.08))
                    ))
            }
            .padding(.horizontal, ears)
            .background(
                NotchShape(topRadius: ears, bottomRadius: bottom)
                    .fill(Color.black)
                    .opacity(face.key == "idle" && !model.hasNotch ? 0 : 1)
                    .shadow(color: .black.opacity(face.isExpanded ? 0.5 : 0), radius: 20, y: 10)
            )
            .onGeometryChange(for: CGSize.self) { proxy in
                proxy.size
            } action: { size in
                model.islandSize = size
            }
            .animation(NotchController.spring, value: face.key)
            Spacer(minLength: 0)
        }
        .frame(width: NotchWindow.size.width, height: NotchWindow.size.height, alignment: .top)
        .environment(\.colorScheme, .dark)
        .foregroundStyle(.white)
    }
}

struct NotchFaceView: View {
    let model: NotchModel
    let face: NotchFace

    var body: some View {
        switch face {
        case .idle:
            Color.clear.frame(width: model.notchSize.width, height: model.notchSize.height)
        case .menu:
            NotchMenu(model: model)
        case .shortcuts:
            NotchShortcuts(model: model)
        case let .result(result):
            NotchResult(model: model, result: result)
        case let .rewrite(rewrite):
            NotchRewrite(model: model, rewrite: rewrite)
        case let .listening(listening, expanded):
            if expanded {
                NotchListening(model: model, listening: listening)
            } else {
                Wings(notch: model.notchSize) {
                    LevelBars(level: listening.level, color: .red)
                } right: {
                    ElapsedText(since: listening.startedAt)
                        .font(.callout.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.red)
                }
            }
        case let .subtitles(subtitles, expanded):
            if expanded {
                NotchSubtitles(model: model, subtitles: subtitles)
            } else {
                Wings(notch: model.notchSize) {
                    HStack(spacing: 5) {
                        PulsingDot(pulsing: subtitles.isRunning)
                        Text("Live").font(.caption.weight(.semibold))
                    }
                } right: {
                    Image(systemName: "captions.bubble.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.accent)
                }
            }
        case let .conversation(conversation, expanded):
            if expanded {
                NotchConversation(model: model, conversation: conversation)
            } else {
                Wings(notch: model.notchSize) {
                    HStack(spacing: 5) {
                        PulsingDot(color: conversation.isLive ? .red : .gray, pulsing: conversation.isLive)
                        Image(systemName: conversation.mode.symbol).font(.system(size: 10))
                    }
                } right: {
                    if let startedAt = conversation.startedAt, conversation.isLive {
                        ElapsedText(since: startedAt)
                            .font(.callout.monospacedDigit().weight(.semibold))
                    } else {
                        Text("\(conversation.lines.count)").font(.callout.monospacedDigit().weight(.semibold))
                    }
                }
            }
        }
    }
}

struct ElapsedText: View {
    let since: Date

    var body: some View {
        TimelineView(.periodic(from: since, by: 1)) { context in
            let seconds = max(0, Int(context.date.timeIntervalSince(since)))
            Text(seconds >= 3600
                 ? String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
                 : String(format: "%d:%02d", seconds / 60, seconds % 60))
        }
    }
}

struct LingoLabel: View {
    var text = "Lingo"

    var body: some View {
        HStack(spacing: 6) {
            AppGlyph(size: 18)
            Text(text).font(.headline)
        }
    }
}

// MARK: - Hover menu

struct NotchMenu: View {
    let model: NotchModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TopBand(notch: model.notchSize) {
                LingoLabel()
            } right: {
                Text("Into \(Preferences.targetLanguage)")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Text(model.hoveredAction?.title ?? "What should Lingo do?")
                .font(.title3.weight(.semibold))
                .padding(.top, 10)
            Text(model.hoveredAction.map { "\($0.display)  ·  \($0.detail)" } ?? "Pick one here, or press the shortcut keys in any app.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .padding(.top, 2)
            HStack(spacing: 0) {
                ForEach(Shortcut.allCases) { shortcut in
                    ActionTile(symbol: shortcut.symbol, title: shortcut.shortTitle) {
                        model.hovering = false
                        model.onRun(shortcut)
                    } onHover: { inside in
                        model.hoveredAction = inside ? shortcut : (model.hoveredAction == shortcut ? nil : model.hoveredAction)
                    }
                }
                ActionTile(symbol: "gearshape", title: "Settings") {
                    model.hovering = false
                    model.onSettings()
                } onHover: { _ in }
            }
            .padding(.top, 12)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
        .frame(width: 600)
    }
}

/// One button in the hover menu, drawn like a Control Center button:
/// a round gray button with a short name under it.
private struct ActionTile: View {
    let symbol: String
    let title: String
    let action: () -> Void
    let onHover: (Bool) -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
        }
        .buttonStyle(ControlCenterButtonStyle(title: title, hover: hover))
        .onHover { inside in
            hover = inside
            onHover(inside)
        }
        .animation(.easeOut(duration: 0.12), value: hover)
    }
}

private struct ControlCenterButtonStyle: ButtonStyle {
    let title: String
    let hover: Bool

    func makeBody(configuration: Configuration) -> some View {
        VStack(spacing: 6) {
            configuration.label
                .font(.title3)
                .foregroundStyle(.primary)
                .frame(width: 40, height: 40)
                .background(Circle().fill(hover ? Theme.controlHover : Theme.control))
                .overlay(Circle().fill(.black.opacity(configuration.isPressed ? 0.2 : 0)))
            Text(title)
                .font(.caption)
                .foregroundStyle(hover ? .primary : .secondary)
                .lineLimit(1)
                .fixedSize()
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }
}

// MARK: - Result card

struct NotchResult: View {
    let model: NotchModel
    let result: ResultModel

    private var target: String { Preferences.targetLanguage }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TopBand(notch: model.notchSize) {
                LingoLabel()
            } right: {
                NotchIconButton(symbol: "xmark", help: "Close (Esc)") { model.onCloseOverlay() }
            }
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(result.title)
                            .font(.headline)
                            .lineLimit(2)
                        if !result.subtitle.isEmpty {
                            Text(result.subtitle)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 8)
                    if result.original != nil {
                        LanguagePopUp(source: result.sourceLanguage, target: target) { language in
                            model.onChangeLanguage(result, language)
                        }
                        .disabled(isWorking)
                    }
                }
                content
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.card))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: 1)
            )
            .padding(.top, 6)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
        .frame(width: 470)
    }

    private var isWorking: Bool {
        if case .working = result.phase { return true }
        return false
    }

    private var borderColor: Color {
        if case .failed = result.phase { return .orange.opacity(0.55) }
        return .white.opacity(0.08)
    }

    @ViewBuilder
    private var content: some View {
        switch result.phase {
        case let .working(label, progress):
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(label).font(.body).foregroundStyle(.secondary)
            }
            if let progress {
                ProgressView(value: progress).progressViewStyle(.linear)
            }
            if let original = result.original {
                originalWell(original)
            }

        case .done:
            if let translation = result.translation {
                Text(translation)
                    .font(.title2)
                    .lineSpacing(2)
                    .lineLimit(16)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let original = result.original, original != result.translation {
                originalWell(original)
            }
            HStack(spacing: 8) {
                NotchActionButton(
                    title: result.copied == "translation" ? "Copied" : "Copy Translation",
                    symbol: result.copied == "translation" ? "checkmark" : "doc.on.doc",
                    kind: .primary
                ) {
                    copy(result.translation, as: "translation")
                }
                if result.original != nil {
                    NotchActionButton(
                        title: result.copied == "original" ? "Copied" : "Copy Original",
                        symbol: result.copied == "original" ? "checkmark" : "text.quote"
                    ) {
                        copy(result.original, as: "original")
                    }
                    if !result.chatOpen {
                        NotchActionButton(title: "Ask", symbol: "bubble.left.and.text.bubble.right") {
                            withAnimation(NotchController.spring) { model.onOpenChat(result) }
                        }
                        .frame(width: 92)
                        .help("Ask Claude about this translation")
                    }
                }
            }
            if result.chatOpen {
                TranslationChat(model: model, result: result)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            Text(footer)
                .font(.subheadline)
                .foregroundStyle(.tertiary)

        case let .failed(message, action):
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(message)
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let original = result.original {
                originalWell(original)
            }
            if let action {
                NotchActionButton(title: action.title, kind: .primary) { model.onErrorAction(action) }
            }
        }
    }

    private func originalWell(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(originalLabel)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
            Text(text)
                .font(.body)
                .foregroundStyle(.secondary)
                .lineLimit(6)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.well))
    }

    private var originalLabel: String {
        switch result.kind {
        case .text: return "Original"
        case .speech: return "What they said"
        case .image: return "What it says"
        }
    }

    private var footer: String {
        switch result.kind {
        case .text: return "Translated by Claude"
        case .speech: return "Speech to text by ElevenLabs · Translated by Claude"
        case .image: return "Text read on this Mac · Translated by Claude"
        }
    }

    private func copy(_ text: String?, as kind: String) {
        guard let text else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        result.copied = kind
    }
}

// MARK: - Listening (⌃⌥L), opened on hover

struct NotchListening: View {
    let model: NotchModel
    let listening: ListeningModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TopBand(notch: model.notchSize) {
                HStack(spacing: 6) {
                    PulsingDot()
                    Text("Recording").font(.headline)
                }
            } right: {
                ElapsedText(since: listening.startedAt)
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(.red)
            }
            HStack(spacing: 12) {
                LevelBars(level: listening.level, color: .red)
                    .scaleEffect(1.3)
                    .frame(width: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Listening to \(listening.appName)")
                        .font(.title3.weight(.semibold))
                    Text("Play the voice note or video, then press Stop.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.top, 10)
            NotchActionButton(title: "Stop and Translate   ⌃⌥L", symbol: "stop.fill", kind: .stop) {
                model.onStopListening()
            }
            .padding(.top, 12)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
        .frame(width: 440)
    }
}

// MARK: - Live subtitles (⌃⌥S)

struct NotchSubtitles: View {
    let model: NotchModel
    let subtitles: SubtitleModel

    var body: some View {
        VStack(spacing: 5) {
            TopBand(notch: model.notchSize) {
                HStack(spacing: 6) {
                    PulsingDot(color: subtitles.isRunning ? .red : .gray, pulsing: subtitles.isRunning)
                    Text("\(subtitles.isRunning ? "Live" : "Stopped") · \(subtitles.appName)")
                        .font(.headline)
                }
            } right: {
                HStack(spacing: 6) {
                    LanguagePopUp(source: subtitles.language, target: subtitles.target) { model.onChangeLiveLanguage($0) }
                    if subtitles.isRunning {
                        NotchIconButton(symbol: "stop.fill", tint: .red, help: "Stop (⌃⌥S)") { model.onStopSubtitles() }
                    }
                    NotchIconButton(symbol: "chevron.up", help: "Make small") {
                        withAnimation(NotchController.spring) { model.collapsed = true }
                    }
                    NotchIconButton(symbol: "xmark", help: "Close") { model.onCloseSubtitles() }
                }
            }

            if let problem = subtitles.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
            if let previous = subtitles.previousEnglish?.english {
                Text(previous)
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(subtitles.currentEnglish?.english ?? (subtitles.heardNow.isEmpty ? subtitles.status : " "))
                    .font(.title.weight(.medium))
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                if subtitles.isTranslating {
                    ProgressView().controlSize(.small)
                }
            }
            .animation(.easeOut(duration: 0.2), value: subtitles.currentEnglish?.id)
            if !subtitles.heardNow.isEmpty {
                Text(subtitles.heardNow)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
        .frame(width: min(720, NotchWindow.size.width - 40))
    }
}

// MARK: - Conversation (⌃⌥C)

struct NotchConversation: View {
    let model: NotchModel
    let conversation: ConversationModel

    var body: some View {
        VStack(spacing: 0) {
            TopBand(notch: model.notchSize) {
                HStack(spacing: 6) {
                    if conversation.isLive {
                        PulsingDot()
                    } else {
                        Image(systemName: conversation.mode.symbol).font(.system(size: 11))
                    }
                    if let startedAt = conversation.startedAt, conversation.state == .live {
                        ElapsedText(since: startedAt)
                            .font(.headline.monospacedDigit())
                    } else {
                        Text("Conversation").font(.headline)
                    }
                }
            } right: {
                HStack(spacing: 5) {
                    if !conversation.lines.isEmpty {
                        NotchIconButton(symbol: conversation.copied ? "checkmark" : "doc.on.doc", help: "Copy the whole conversation") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(conversation.transcript(), forType: .string)
                            conversation.copied = true
                        }
                    }
                    switch conversation.state {
                    case .live, .starting:
                        NotchIconButton(symbol: "stop.fill", tint: .red, help: "Stop (⌃⌥C)") { model.onStopConversation() }
                    case .stopped:
                        NotchIconButton(symbol: "play.fill", tint: .accentColor, help: "Start again") { model.onStartConversation() }
                    case .ready:
                        EmptyView()
                    }
                    NotchIconButton(symbol: "chevron.up", help: "Make small") {
                        withAnimation(NotchController.spring) { model.collapsed = true }
                    }
                    NotchIconButton(symbol: "xmark", help: "Close") { model.onCloseConversation() }
                }
            }
            .padding(.horizontal, 14)

            ConversationBody(
                model: conversation,
                height: min(520, model.screenHeight * 0.58),
                onStart: model.onStartConversation,
                onChangeLanguage: model.onChangeLiveLanguage
            )
        }
        .padding(.bottom, 6)
        .frame(width: 470)
    }
}

// MARK: - Shortcut list (⌃⌥/)

struct NotchShortcuts: View {
    let model: NotchModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TopBand(notch: model.notchSize) {
                LingoLabel(text: "Shortcuts")
            } right: {
                NotchIconButton(symbol: "xmark", help: "Close (Esc)") { model.onCloseOverlay() }
            }
            Text("Hold Control and Option, then press the key. Works in every app.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.top, 8)
                .padding(.bottom, 10)
            ShortcutsList()
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 14)
        .frame(width: 520)
    }
}

// MARK: - Language pop-up (on a result)

/// "Malay → English ⌃⌄": a macOS pop-up button. Its menu picks the language to translate into;
/// picking one translates the result again and keeps that language for next time.
struct LanguagePopUp: View {
    let source: String?
    let target: String
    let onPick: (String) -> Void
    @State private var anchor = MenuAnchor()
    @Environment(\.isEnabled) private var isEnabled

    /// Common choices; any other language can be typed in Settings.
    static let languages = [
        "Arabic", "Bengali", "Chinese (Simplified)", "Chinese (Traditional)", "English", "French", "German",
        "Hindi", "Indonesian", "Japanese", "Korean", "Malay", "Spanish", "Tagalog", "Tamil", "Thai", "Urdu", "Vietnamese",
    ]

    var body: some View {
        Button(action: showMenu) {
            HStack(spacing: 5) {
                Text(source.map { "\($0) → \(target)" } ?? "Into \(target)")
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2.weight(.semibold))
            }
        }
        .buttonStyle(MacPopUpButtonStyle())
        .opacity(isEnabled ? 1 : 0.5)
        .background(MenuAnchorView(anchor: anchor))
        .help("Translate into another language")
    }

    private func showMenu() {
        let menu = NSMenu()
        var choices = Self.languages
        if !choices.contains(target) { choices.insert(target, at: 0) }
        for language in choices {
            let item = ClosureMenuItem(language) { onPick(language) }
            item.state = language == target ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem("More Languages in Settings…") { SettingsWindowController.shared.show(.general) })
        guard let view = anchor.view else { return }
        // Like a macOS pop-up button: the checked language sits over the button.
        menu.popUp(positioning: menu.items.first { $0.state == .on }, at: NSPoint(x: -10, y: view.isFlipped ? view.bounds.height - 3 : 3), in: view)
    }
}

/// A compact macOS pop-up button look, drawn by hand for the same reason as `MacButtonStyle`.
struct MacPopUpButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        configuration.label
            .font(.callout)
            .foregroundStyle(.primary)
            .padding(.leading, 9)
            .padding(.trailing, 7)
            .frame(height: 22)
            .background(shape.fill(Theme.control))
            .overlay(shape.fill(.black.opacity(configuration.isPressed ? 0.2 : 0)))
            .contentShape(shape)
    }
}

/// Holds the AppKit view under a SwiftUI control, so a menu can open right at it.
final class MenuAnchor {
    weak var view: NSView?
}

struct MenuAnchorView: NSViewRepresentable {
    let anchor: MenuAnchor

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        anchor.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        anchor.view = view
    }
}
