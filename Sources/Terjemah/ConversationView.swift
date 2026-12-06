import AppKit
import SwiftUI

/// The inside of the conversation island: pick Meeting or In person, then a live,
/// chat-like transcript in English, with the sound sources at the bottom.
struct ConversationBody: View {
    let model: ConversationModel
    let height: CGFloat
    let onStart: () -> Void
    var onChangeLanguage: (String) -> Void = { _ in }

    var body: some View {
        VStack(spacing: 0) {
            if model.state == .ready {
                chooser
            } else {
                transcript
            }
            footer
        }
        .frame(height: height)
    }

    // MARK: Choose a mode

    private var chooser: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("What are you listening to?")
                .font(.title3.weight(.semibold))
                .padding(.top, 8)
            ForEach(ConversationMode.allCases) { mode in
                modeCard(mode)
            }
            Label(
                "In meetings, wear headphones so your microphone doesn't pick up the other side.",
                systemImage: "headphones"
            )
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            if let problem = model.problem {
                problemLabel(problem)
            }
            Spacer(minLength: 0)
            NotchActionButton(title: "Start Listening", symbol: "waveform", kind: .primary, action: onStart)
            Text("⌃⌥C opens, starts, stops and closes this.")
                .font(.subheadline)
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 10)
        .frame(maxHeight: .infinity)
    }

    private func modeCard(_ mode: ConversationMode) -> some View {
        let selected = model.mode == mode
        return Button {
            model.mode = mode
        } label: {
            HStack(spacing: 12) {
                Image(systemName: mode.symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(selected ? Theme.accent : Color.white.opacity(0.1)))
                VStack(alignment: .leading, spacing: 3) {
                    Text(mode.title)
                        .font(.headline)
                    Text(mode.detail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 17))
                    .foregroundStyle(selected ? Theme.accent : Color.white.opacity(0.3))
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.white.opacity(selected ? 0.1 : 0.05)))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(selected ? Theme.accent : .white.opacity(0.06))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Transcript

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 12) {
                    if let problem = model.problem {
                        problemLabel(problem)
                    }
                    if model.lines.isEmpty && model.problem == nil {
                        emptyHint
                    }
                    ForEach(model.lines) { line in
                        ConversationLineView(line: line, label: model.label(for: line.speaker))
                            .id(line.id)
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }
                    partials
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .animation(.easeOut(duration: 0.2), value: model.lines.count)
            }
            .scrollIndicators(.never)
            .defaultScrollAnchor(.bottom)
            .onChange(of: model.lines.count) { scrollDown(proxy) }
            .onChange(of: model.theirPartial) { scrollDown(proxy) }
            .onChange(of: model.myPartial) { scrollDown(proxy) }
        }
    }

    private func scrollDown(_ proxy: ScrollViewProxy) {
        withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo("bottom", anchor: .bottom) }
    }

    private var emptyHint: some View {
        VStack(spacing: 8) {
            Image(systemName: "waveform")
                .font(.system(size: 28))
                .foregroundStyle(Theme.accent)
                .symbolEffect(.variableColor.iterative, isActive: model.state == .live)
            Text(model.state == .live ? "Listening…" : model.status)
                .font(.headline)
            Text(model.mode == .meeting
                 ? "Talk, or let the meeting play. Each sentence appears here in \(model.target)."
                 : "Talk normally. Each sentence appears here in \(model.target).")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.vertical, 50)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var partials: some View {
        if !model.theirPartial.isEmpty {
            partialRow(model.theirPartial, mine: false)
        }
        if !model.myPartial.isEmpty {
            partialRow(model.myPartial, mine: true)
        }
    }

    private func partialRow(_ text: String, mine: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "ellipsis")
                .symbolEffect(.variableColor.iterative)
            Text(text)
                .lineLimit(3)
        }
        .font(.body)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill((mine ? ConversationLineView.myBubble : ConversationLineView.theirBubble).opacity(0.45))
        )
        .frame(maxWidth: 340, alignment: mine ? .trailing : .leading)
        .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
    }

    private func problemLabel(_ problem: String) -> some View {
        Label(problem, systemImage: "exclamationmark.triangle.fill")
            .font(.callout)
            .foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.orange.opacity(0.12)))
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 14) {
            if model.mode == .meeting {
                source("Computer sound", symbol: "speaker.wave.2.fill", level: model.theirLevel)
            }
            source(model.mode == .meeting ? "Your mic" : "Microphone", symbol: "mic.fill", level: model.myLevel)
            Spacer()
            // The pulsing dot up top already says it's live; only say so when it's not plain sailing.
            if ["Starting…", "Connecting…", "Reconnecting…"].contains(model.status), model.state != .ready {
                Text(model.status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            LanguagePopUp(source: nil, target: model.target, onPick: onChangeLanguage)
                .layoutPriority(1) // when space is short, the source names shorten first
        }
        .padding(.horizontal, 14)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(0.05)))
        .padding(.horizontal, 8)
    }

    private func source(_ title: String, symbol: String, level: Float) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 10))
            Text(title)
                .font(.subheadline)
                .lineLimit(1)
            if model.state == .live {
                LevelBars(level: level, color: Theme.accent)
                    .scaleEffect(0.7)
            }
        }
        .foregroundStyle(.secondary)
    }
}

/// One line of the conversation, as a chat bubble. Yours on the right, others on the left.
struct ConversationLineView: View {
    let line: ConversationModel.Line
    let label: String

    /// macOS system colours, only for the small dot that tells speakers apart.
    private static let palette: [Color] = [
        Color(nsColor: .systemGreen), Color(nsColor: .systemOrange), Color(nsColor: .systemPink),
        Color(nsColor: .systemPurple), Color(nsColor: .systemYellow), Color(nsColor: .systemTeal),
        Color(nsColor: .systemIndigo),
    ]
    /// Bubbles like Messages: system blue for you, neutral gray for everyone else.
    static let myBubble = Color(nsColor: .systemBlue)
    static let theirBubble = Color(white: 0.17)
    private static let timeFormat: DateFormatter = {
        let format = DateFormatter()
        format.timeStyle = .short
        return format
    }()

    private var mine: Bool { line.speaker.isMe }
    /// "Speaker 2 · Hindi · 2:56 PM", like the small sender line in Messages.
    private var header: String {
        var parts = [label]
        if let language = line.languageName, line.showsOriginal { parts.append(language) }
        parts.append(Self.timeFormat.string(from: line.time))
        return parts.joined(separator: " · ")
    }

    // Label colours: the system ones on gray; white on your blue bubble, as Messages does.
    private var primaryText: AnyShapeStyle { mine ? AnyShapeStyle(Color.white) : AnyShapeStyle(.primary) }
    private var secondaryText: AnyShapeStyle { mine ? AnyShapeStyle(Color.white.opacity(0.8)) : AnyShapeStyle(.secondary) }

    private var dot: Color { mine ? Self.myBubble : Self.palette[line.speaker.index % Self.palette.count] }

    var body: some View {
        VStack(alignment: mine ? .trailing : .leading, spacing: 4) {
            HStack(spacing: 5) {
                Circle().fill(dot).frame(width: 6, height: 6)
                Text(header)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 6)

            VStack(alignment: .leading, spacing: 5) {
                if let english = line.english {
                    Text(english)
                        .font(.title3)
                        .foregroundStyle(primaryText)
                    if line.showsOriginal {
                        Text(line.original)
                            .font(.callout)
                            .foregroundStyle(secondaryText)
                    }
                } else {
                    Text(line.original)
                        .font(.title3)
                        .foregroundStyle(primaryText)
                    if line.failed {
                        Text("Couldn't translate this line")
                            .font(.subheadline)
                            .foregroundStyle(mine ? AnyShapeStyle(Color.white) : AnyShapeStyle(Color.orange))
                    } else {
                        HStack(spacing: 5) {
                            ProgressView().controlSize(.mini)
                            Text("Translating…").font(.subheadline)
                        }
                        .foregroundStyle(secondaryText)
                    }
                }
            }
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(mine ? Self.myBubble : Self.theirBubble)
            )
            .frame(maxWidth: 350, alignment: mine ? .trailing : .leading)
        }
        .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
    }
}
