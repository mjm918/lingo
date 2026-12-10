import SwiftUI

// MARK: - Rewrite card (⌃⌥R, ⌃⌥P)

/// The person's text, what Claude made of it, and the styles to pick from. Picking a style
/// rewrites the text and puts it in place of theirs; Revert brings theirs back.
struct NotchRewrite: View {
    let model: NotchModel
    let rewrite: RewriteModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TopBand(notch: model.notchSize) {
                LingoLabel()
            } right: {
                NotchIconButton(symbol: "xmark", help: "Close (Esc)") { model.onCloseOverlay() }
            }
            VStack(alignment: .leading, spacing: 12) {
                header
                content
                    .transition(.opacity.combined(with: .move(edge: .top)))
                StyleGrid(rewrite: rewrite) { style in
                    model.onRewrite(rewrite, style)
                } custom: {
                    model.onTypeStyle(rewrite)
                }
                if rewrite.typing {
                    CustomStyleField(rewrite: rewrite) { model.onRewrite(rewrite, .custom($0)) }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.card))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(isFailed ? .orange.opacity(0.55) : .white.opacity(0.08), lineWidth: 1)
            )
            .padding(.top, 6)
            .animation(NotchController.spring, value: phaseKey)
            .animation(NotchController.spring, value: rewrite.typing)
            .animation(.easeOut(duration: 0.2), value: rewrite.place)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
        .frame(width: 470)
    }

    private var isFailed: Bool {
        if case .failed = rewrite.phase { return true }
        return false
    }

    private var phaseKey: String {
        switch rewrite.phase {
        case .choosing: return "choosing"
        case .working: return "working"
        case .done: return "done-\(rewrite.style?.id ?? "")"
        case .failed: return "failed"
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.headline)
                .lineLimit(1)
                .contentTransition(.opacity)
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private var title: String {
        switch rewrite.phase {
        case .choosing: return "How should it read?"
        case .working: return rewrite.style?.isProofread == true ? "Proofreading" : "Rewriting"
        case .failed: return "Couldn't rewrite it"
        case .done:
            guard let style = rewrite.style else { return "Rewritten" }
            if style.isCustom { return "Rewritten: \(style.title)" }
            return style.isProofread ? "Proofread" : style.title
        }
    }

    private var subtitle: String {
        let words = rewrite.wordCount == 1 ? "1 word" : "\(rewrite.wordCount) words"
        let place = rewrite.editability == .readOnly ? " (read only)" : ""
        return "\(words) from \(rewrite.appName)\(place)"
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        switch rewrite.phase {
        case .choosing:
            original
        case let .working(label):
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(label).font(.body).foregroundStyle(.secondary)
                }
                original
            }
        case .done:
            VStack(alignment: .leading, spacing: 10) {
                if let result = rewrite.result {
                    Text(resultText(result))
                        .font(.title3)
                        .lineSpacing(2)
                        .lineLimit(14)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let note = rewrite.note {
                    status(note)
                }
                actions
            }
        case let .failed(message, action):
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(message)
                        .font(.body)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let action {
                    NotchActionButton(title: action.title, kind: .primary) { model.onErrorAction(action) }
                }
                if rewrite.place == .replaced {
                    // The last style is still in the app: keep the way back.
                    NotchActionButton(title: "Revert", symbol: "arrow.uturn.backward") { model.onRevertRewrite(rewrite) }
                        .disabled(rewrite.placing)
                }
            }
        }
    }

    private var original: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Your text")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
            Text(rewrite.core)
                .font(.body)
                .foregroundStyle(.secondary)
                .lineLimit(5)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.well))
    }

    /// Proofreading marks the words it changed; a rewrite changes most of them, so it doesn't.
    private func resultText(_ result: String) -> AttributedString {
        if rewrite.style?.isProofread == true {
            return RewriteModel.marked(result.trimmed, against: rewrite.core)
        }
        return AttributedString(result.trimmed)
    }

    private func status(_ note: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if rewrite.place == .replaced {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .transition(.scale.combined(with: .opacity))
            }
            Text(note)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
        }
        .font(.callout)
        .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private var actions: some View {
        if let result = rewrite.result, result != rewrite.original {
            HStack(spacing: 8) {
                switch rewrite.place {
                case .replaced:
                    NotchActionButton(title: "Revert", symbol: "arrow.uturn.backward") { model.onRevertRewrite(rewrite) }
                    copyButton(kind: .secondary)
                case .original where rewrite.editability != .readOnly:
                    NotchActionButton(title: "Replace", symbol: "arrow.left.arrow.right", kind: .primary) {
                        model.onReplaceRewrite(rewrite)
                    }
                    copyButton(kind: .secondary)
                default:
                    copyButton(kind: .primary)
                }
            }
            .disabled(rewrite.placing)
        }
    }

    private func copyButton(kind: MacButtonStyle.Kind) -> some View {
        NotchActionButton(
            title: rewrite.copied ? "Copied" : "Copy",
            symbol: rewrite.copied ? "checkmark" : "doc.on.doc",
            kind: kind
        ) {
            guard let result = rewrite.result else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(result.trimmed, forType: .string)
            rewrite.copied = true
        }
    }
}

// MARK: - Styles

/// Five buttons a row: Proofread, the styles, and Custom… to describe one.
private struct StyleGrid: View {
    let rewrite: RewriteModel
    let pick: (RewriteStyle) -> Void
    let custom: () -> Void

    var body: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 5)
        LazyVGrid(columns: columns, spacing: 6) {
            ForEach(RewriteStyle.presets) { style in
                StyleButton(title: style.title, selected: rewrite.style?.id == style.id && !rewrite.typing) {
                    pick(style)
                }
            }
            StyleButton(title: "Custom…", selected: rewrite.typing || rewrite.style?.isCustom == true) {
                custom()
            }
        }
        .disabled(rewrite.isWorking || rewrite.placing)
        .opacity(rewrite.isWorking || rewrite.placing ? 0.55 : 1)
    }
}

private struct StyleButton: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Text(title)
        }
        .buttonStyle(StyleButtonStyle(selected: selected, hover: hover))
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.12), value: hover)
        .animation(.easeOut(duration: 0.18), value: selected)
    }
}

/// Like `MacButtonStyle`, smaller: gray, or filled with the accent colour when picked.
/// The text keeps its weight either way.
private struct StyleButtonStyle: ButtonStyle {
    let selected: Bool
    let hover: Bool

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        configuration.label
            .font(.callout)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .foregroundStyle(selected ? Color.white : Color.primary)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity)
            .frame(height: 28)
            .background(shape.fill(selected ? Color.accentColor : hover ? Theme.controlHover : Theme.control))
            .overlay(shape.fill(.black.opacity(configuration.isPressed ? 0.2 : 0)))
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
            .contentShape(shape)
    }
}

/// "Describe it…": the person's own style, typed in the notch.
private struct CustomStyleField: View {
    @Bindable var rewrite: RewriteModel
    let submit: (String) -> Void
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            TextField("", text: $rewrite.custom, prompt: Text("Describe it, like “confident, for my boss”"))
                .textFieldStyle(.plain)
                .font(.body)
                .focused($focused)
                .onSubmit(send)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.well))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(Color.accentColor.opacity(focused ? 0.7 : 0), lineWidth: 2)
                )
                .animation(.easeOut(duration: 0.15), value: focused)
            NotchActionButton(title: "Rewrite", kind: .primary, action: send)
                .frame(width: 92)
                .disabled(rewrite.custom.trimmed.isEmpty)
                .opacity(rewrite.custom.trimmed.isEmpty ? 0.55 : 1)
        }
        .onAppear {
            DispatchQueue.main.async { focused = true }
        }
    }

    private func send() {
        let text = rewrite.custom.trimmed
        guard !text.isEmpty else { return }
        UserDefaults.standard.set(text, forKey: "customRewriteStyle")
        submit(text)
    }
}
