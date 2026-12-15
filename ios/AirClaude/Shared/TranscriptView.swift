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
                if !message.images.isEmpty {
                    ImageGrid(urls: message.images)
                }
                if !message.text.isEmpty {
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
                }

                HStack(spacing: 4) {
                    if isSpeaking {
                        Image(systemName: "speaker.wave.2.fill")
                            .symbolEffect(.variableColor.iterative, options: .repeating)
                    }
                    Text(message.timestamp, style: .time)
                    if let t = message.tokens {
                        Text("·")
                        Image(systemName: "bolt.fill").imageScale(.small)
                        Text("\(TokenUsage.short(t.total)) tokens")
                            .monospacedDigit()
                    }
                }
                .accessibilityElement(children: .combine)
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

// MARK: - Images in the chat (like a messaging app)

/// One image large, or a 2-column grid; tap to open it full screen
struct ImageGrid: View {
    let urls: [URL]
    @State private var opened: URL?

    private let width: CGFloat = 240

    var body: some View {
        let single = urls.count == 1
        let columns = Array(repeating: GridItem(.fixed((width - 4) / 2), spacing: 4), count: single ? 1 : 2)
        LazyVGrid(columns: single ? [GridItem(.fixed(width))] : columns, spacing: 4) {
            ForEach(urls, id: \.self) { url in
                Button { opened = url } label: {
                    RemoteImage(url: url, contentMode: .fill)
                        .frame(width: single ? width : (width - 4) / 2,
                               height: single ? width * 0.75 : (width - 4) / 2)
                        .clipped()
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressableStyle())
            }
        }
        .padding(3)
        .background(Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5))
        .fullScreenCover(item: $opened) { url in
            ImageViewer(url: url)
        }
    }
}

extension URL: @retroactive Identifiable {
    public var id: String { absoluteString }
}

/// Loads an image from the Mac, keeping it in memory so scrolling doesn't reload it
struct RemoteImage: View {
    let url: URL
    var contentMode: ContentMode = .fit
    @State private var image: UIImage?
    @State private var failed = false

    static let cache = NSCache<NSURL, UIImage>()

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().aspectRatio(contentMode: contentMode)
                    .transition(.opacity)
            } else {
                Rectangle().fill(Color.white.opacity(0.06))
                if failed {
                    Image(systemName: "photo.badge.exclamationmark").foregroundStyle(.secondary)
                } else {
                    ProgressView().tint(.secondary)
                }
            }
        }
        .animation(.easeOut(duration: 0.2), value: image != nil)
        .task(id: url) { await load() }
    }

    private func load() async {
        if let hit = Self.cache.object(forKey: url as NSURL) { image = hit; return }
        for attempt in 0..<3 {
            if let (data, _) = try? await URLSession.shared.data(from: url), let img = UIImage(data: data) {
                Self.cache.setObject(img, forKey: url as NSURL)
                image = img
                return
            }
            try? await Task.sleep(for: .seconds(Double(attempt + 1)))
        }
        failed = true
    }
}

/// Full screen: pinch to zoom, double-tap to zoom, drag down to close, share or save
struct ImageViewer: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero
    @State private var dragDown: CGFloat = 0

    var body: some View {
        ZStack {
            Color.black.opacity(1 - min(0.6, abs(dragDown) / 600)).ignoresSafeArea()
            RemoteImage(url: url)
                .scaleEffect(scale)
                .offset(x: offset.width, y: offset.height + dragDown)
                .gesture(
                    MagnifyGesture()
                        .onChanged { scale = max(1, min(5, lastScale * $0.magnification)) }
                        .onEnded { _ in
                            lastScale = scale
                            if scale == 1 { withAnimation(.smooth(duration: 0.25)) { offset = .zero }; lastOffset = .zero }
                        }
                        .simultaneously(with: DragGesture()
                            .onChanged { v in
                                if scale > 1 {
                                    offset = CGSize(width: lastOffset.width + v.translation.width,
                                                    height: lastOffset.height + v.translation.height)
                                } else {
                                    dragDown = v.translation.height
                                }
                            }
                            .onEnded { v in
                                if scale > 1 { lastOffset = offset; return }
                                // A quick flick is enough, no need to drag far
                                if abs(v.translation.height) > 120 || abs(v.velocity.height) > 800 {
                                    dismiss()
                                } else {
                                    withAnimation(.smooth(duration: 0.25)) { dragDown = 0 }
                                }
                            })
                )
                .onTapGesture(count: 2) {
                    withAnimation(.smooth(duration: 0.3)) {
                        if scale > 1 { scale = 1; offset = .zero } else { scale = 2.5 }
                    }
                    lastScale = scale; lastOffset = offset
                }
        }
        .overlay(alignment: .top) {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.headline)
                        .frame(width: 44, height: 44)
                        .liquidGlass(in: Circle())
                }
                .accessibilityLabel(L("Close", "Cerrar"))
                Spacer()
                if let img = RemoteImage.cache.object(forKey: url as NSURL) {
                    ShareLink(item: Image(uiImage: img), preview: SharePreview(L("Screenshot", "Captura"), image: Image(uiImage: img))) {
                        Image(systemName: "square.and.arrow.up").font(.headline)
                            .frame(width: 44, height: 44)
                            .liquidGlass(in: Circle())
                    }
                    .accessibilityLabel(L("Share or save", "Compartir o guardar"))
                }
            }
            .buttonStyle(PressableStyle())
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .opacity(dragDown == 0 ? 1 : 0)
        }
        .preferredColorScheme(.dark)
    }
}
