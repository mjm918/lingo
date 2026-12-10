import SwiftUI

// MARK: - Follow-up chat under a translation

/// Questions about a translation and Claude's answers, like a Messages thread, with a box to ask.
struct TranslationChat: View {
    let model: NotchModel
    @Bindable var result: ResultModel
    @State private var contentHeight: CGFloat = 0

    /// One click to ask the usual things.
    private static let starters = [
        ("Explain it", "Explain what this means, and anything a translation can miss."),
        ("Is it polite?", "What's the tone? Is it polite, rude, joking or flirty?"),
        ("Help me reply", "Help me write a short reply to this."),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if result.chat.isEmpty && !result.asking {
                HStack(spacing: 6) {
                    ForEach(Self.starters, id: \.0) { starter in
                        StyleButton(title: starter.0, selected: false) { model.onAsk(result, starter.1) }
                    }
                }
            } else {
                thread
            }
            if let problem = result.chatProblem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            QuestionField(model: model, result: result)
        }
        .animation(NotchController.spring, value: result.chat.count)
        .animation(NotchController.spring, value: result.asking)
    }

    /// The questions and answers. Grows with them, then scrolls, newest at the bottom.
    private var thread: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(Array(result.chat.enumerated()), id: \.offset) { _, turn in
                        ChatBubble(text: turn.text, mine: turn.isMe)
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }
                    if result.asking {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("Claude is thinking…").font(.callout).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 4)
                        .transition(.opacity)
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
            }
            .scrollIndicators(.automatic)
            .frame(height: min(contentHeight, 280))
            .onChange(of: result.chat.count) { scrollToEnd(proxy) }
            .onChange(of: result.asking) { scrollToEnd(proxy) }
            .onAppear { proxy.scrollTo("end", anchor: .bottom) }
        }
    }

    private func scrollToEnd(_ proxy: ScrollViewProxy) {
        withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("end", anchor: .bottom) }
    }
}

/// A Messages-style bubble: the person's questions in blue on the right, Claude's answers in gray on the left.
private struct ChatBubble: View {
    let text: String
    let mine: Bool

    var body: some View {
        Text(text)
            .font(.body)
            .foregroundStyle(mine ? Color.white : Color.primary)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(mine ? ConversationLineView.myBubble : Color.white.opacity(0.1))
            )
            .frame(maxWidth: 340, alignment: mine ? .trailing : .leading)
            .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
    }
}

/// "Ask about this translation…" and a Send button. It borrows the keyboard from the app underneath.
private struct QuestionField: View {
    let model: NotchModel
    @Bindable var result: ResultModel
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            TextField("", text: $result.chatDraft, prompt: Text("Ask about this translation…"))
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
            NotchActionButton(title: "Send", kind: .primary, action: send)
                .frame(width: 80)
                .disabled(!canSend)
                .opacity(canSend ? 1 : 0.55)
        }
        .onAppear {
            DispatchQueue.main.async { focused = true }
        }
    }

    private var canSend: Bool { !result.asking && !result.chatDraft.trimmed.isEmpty }

    private func send() {
        guard canSend else { return }
        model.onAsk(result, result.chatDraft)
        focused = true
    }
}
