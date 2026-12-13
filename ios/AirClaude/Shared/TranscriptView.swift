import SwiftUI

private let accent = Color(red: 217/255, green: 119/255, blue: 87/255)

/// The conversation as a chat: your messages on the right, Claude's on the left,
/// plus what you're saying live and a "thinking" bubble.
struct ChatView<Empty: View>: View {
    let messages: [TranscriptMessage]
    let state: VoiceState
    let liveText: String
    @ViewBuilder let empty: () -> Empty

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 10) {
                    if messages.isEmpty && state != .listening && state != .thinking {
                        empty().padding(.top, 40)
                    }
                    ForEach(Array(messages.enumerated()), id: \.element.id) { index, message in
                        MessageBubble(message: message,
                                      isSpeaking: state == .speaking && index == messages.count - 1
                                          && message.role == .assistant)
                    }
                    if state == .listening {
                        ListeningBubble(text: liveText)
                    }
                    if state == .thinking {
                        ThinkingBubble()
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .defaultScrollAnchor(.bottom)
            .onChange(of: messages.count) { _, _ in scroll(proxy) }
            .onChange(of: liveText) { _, _ in scroll(proxy, animated: false) }
            .onChange(of: state) { _, _ in scroll(proxy) }
        }
    }

    private func scroll(_ proxy: ScrollViewProxy, animated: Bool = true) {
        if animated {
            withAnimation(.smooth(duration: 0.3)) { proxy.scrollTo("bottom", anchor: .bottom) }
        } else {
            proxy.scrollTo("bottom", anchor: .bottom)
        }
    }
}

struct MessageBubble: View {
    let message: TranscriptMessage
    var isSpeaking = false

    private var isUser: Bool { message.role == .user }

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            if isUser { Spacer(minLength: 48) } else { ClaudeAvatar() }

            VStack(alignment: isUser ? .trailing : .leading, spacing: 4) {
                Text(message.text)
                    .font(.body)
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        isUser ? AnyShapeStyle(accent.gradient) : AnyShapeStyle(Color.white.opacity(0.09)),
                        in: RoundedRectangle(cornerRadius: 22, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .strokeBorder(Color.white.opacity(isUser ? 0.18 : 0.08), lineWidth: 0.5)
                    )

                HStack(spacing: 4) {
                    if isSpeaking {
                        Image(systemName: "speaker.wave.2.fill")
                            .symbolEffect(.variableColor.iterative, options: .repeating)
                    }
                    Text(message.timestamp, style: .time)
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
            }
            .contextMenu {
                Button {
                    UIPasteboard.general.string = message.text
                } label: {
                    Label(L("Copy", "Copiar"), systemImage: "doc.on.doc")
                }
            }

            if !isUser { Spacer(minLength: 48) }
        }
        .transition(.bubble(fromTrailing: isUser))
    }
}

/// What you're saying right now, before it's sent
struct ListeningBubble: View {
    let text: String

    var body: some View {
        HStack {
            Spacer(minLength: 48)
            HStack(spacing: 8) {
                Image(systemName: "waveform")
                    .symbolEffect(.variableColor.iterative, options: .repeating)
                    .foregroundStyle(accent)
                Text(text.isEmpty ? L("Listening…", "Te escucho…") : text)
                    .foregroundStyle(text.isEmpty ? .secondary : .primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .liquidGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous), tint: accent.opacity(0.2))
            .animation(.smooth(duration: 0.2), value: text.isEmpty)
        }
        .transition(.bubble(fromTrailing: true))
    }
}

/// Three dots while Claude works
struct ThinkingBubble: View {
    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            ClaudeAvatar()
            TimelineView(.animation) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                HStack(spacing: 5) {
                    ForEach(0..<3) { i in
                        Circle()
                            .fill(Color.secondary)
                            .frame(width: 8, height: 8)
                            .opacity(0.35 + 0.65 * max(0, sin((t * 4) - Double(i) * 0.7)))
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .liquidGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            Spacer()
        }
        .transition(.bubble(fromTrailing: false))
    }
}

struct ClaudeAvatar: View {
    var body: some View {
        Image(systemName: "sparkle")
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 28, height: 28)
            .background(accent.gradient, in: Circle())
    }
}
