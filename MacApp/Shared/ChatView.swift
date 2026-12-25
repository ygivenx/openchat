import SwiftUI

/// The messages of the selected chat and the composer below them.
struct ChatView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var history: ChatStore
    @EnvironmentObject private var requests: ChatRequestController
    @State private var draft = ""

    var body: some View {
        VStack(spacing: 0) {
            if let session = history.selected, !session.messages.isEmpty {
                MessageList(session: session, isActive: requests.isActive(session.id))
                    .id(session.id)
            } else {
                ScrollView { emptyState }
            }
            Divider()
            ComposerView(input: $draft)
        }
        .background(Theme.background)
        .sheet(item: $model.editing) { EditMessageView(message: $0) }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            LogoView(size: 48).padding(.bottom, 4)
            Text("How can I help?").font(.title2.weight(.medium))
            Text("Chat with any compatible model. History stays on this device.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            ViewThatFits {
                HStack(spacing: 8) { suggestions }
                VStack(spacing: 8) { suggestions }
            }
            .padding(.top, 8)
        }
        .padding(.horizontal, 24)
        .padding(.top, 100)
        .frame(maxWidth: .infinity)
    }

    private var suggestions: some View {
        ForEach(["Explain a concept", "Draft a message", "Review code"], id: \.self) { title in
            Button(title) { draft = title + ": " }
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
    }
}

private struct MessageList: View {
    let session: ChatSession
    let isActive: Bool

    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var history: ChatStore
    /// Whether the list moves along with an answer that is being written.
    @State private var isFollowing = true
    @State private var tracker = ScrollTracker()

    var body: some View {
        ScrollViewReader { proxy in
            GeometryReader { viewport in
                ScrollView {
                    VStack(spacing: 0) {
                        messages
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .background(GeometryReader { content in
                        let frame = content.frame(in: .named("chat"))
                        Color.clear.preference(
                            key: ScrollPosition.Key.self,
                            value: ScrollPosition(top: frame.minY, bottom: frame.maxY)
                        )
                    })
                }
                .coordinateSpace(name: "chat")
                .modifier(BottomAnchor())
                #if os(iOS)
                .scrollDismissesKeyboard(.interactively)
                #endif
                .onPreferenceChange(ScrollPosition.Key.self) { position in
                    let follows = tracker.follows(
                        position, height: viewport.size.height, was: isFollowing
                    )
                    if follows != isFollowing { isFollowing = follows }
                }
            }
            .onAppear { proxy.scrollTo("bottom", anchor: .bottom) }
            .onChange(of: session.messages.count) { _ in
                isFollowing = true
                proxy.scrollTo("bottom", anchor: .bottom)
            }
            .onChange(of: growth) { _ in
                if isFollowing { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .overlay(alignment: .bottom) {
                if !isFollowing {
                    Button {
                        isFollowing = true
                        withAnimation(.easeOut(duration: 0.15)) {
                            proxy.scrollTo("bottom", anchor: .bottom)
                        }
                    } label: {
                        Image(systemName: "arrow.down")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(width: 32, height: 32)
                            .background(.regularMaterial, in: Circle())
                            .overlay(Circle().strokeBorder(Theme.border))
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, 10)
                    .accessibilityLabel("Jump to bottom")
                }
            }
        }
    }

    private var messages: some View {
        LazyVStack(alignment: .leading, spacing: 24) {
            ForEach(session.messages) { message in
                MessageView(
                    message: message,
                    imageData: history.imageData(for: message),
                    isWriting: isActive && message.id == session.messages.last?.id,
                    isBusy: isActive,
                    isLast: message.id == session.messages.last?.id,
                    actions: .init(
                        edit: { model.editing = message },
                        regenerate: { model.regenerate(message.id) }
                    )
                )
                .equatable()
            }
        }
        .padding(.vertical, 24)
        .padding(.horizontal, 20)
        .frame(maxWidth: Theme.readingWidth + 40)
        .frame(maxWidth: .infinity)
    }

    /// Changes whenever the newest message gets longer.
    private var growth: Int {
        guard let last = session.messages.last else { return 0 }
        return last.text.utf8.count + last.reasoning.utf8.count + last.steps.count
            + (last.error == nil ? 0 : 1)
    }
}

private struct ScrollPosition: Equatable {
    var top: CGFloat = 0
    var bottom: CGFloat = 0

    struct Key: PreferenceKey {
        static var defaultValue: ScrollPosition { ScrollPosition() }
        static func reduce(value: inout ScrollPosition, nextValue: () -> ScrollPosition) {
            value = nextValue()
        }
    }
}

/// Tells a scroll by the user from content that grows: only the user moves it down.
private final class ScrollTracker {
    private var lastTop: CGFloat?

    func follows(_ position: ScrollPosition, height: CGFloat, was: Bool) -> Bool {
        defer { lastTop = position.top }
        if position.bottom - height < 40 { return true }
        guard let lastTop else { return was }
        return position.top > lastTop + 2 ? false : was
    }
}

private struct BottomAnchor: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 14.0, iOS 17.0, *) {
            content.defaultScrollAnchor(.bottom)
        } else {
            content
        }
    }
}

private struct EditMessageView: View {
    let message: ChatMessage
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var text: String

    init(message: ChatMessage) {
        self.message = message
        _text = State(initialValue: message.text)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Edit message").font(.headline)
            TextEditor(text: $text)
                .font(.system(size: 14))
                .frame(minHeight: 140)
                .padding(6)
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.border))
            Text("The messages after this one are replaced with a new answer.")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Send") { model.finishEditing(message, text: trimmed) }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(trimmed.isEmpty && message.imageFilename == nil && message.files.isEmpty)
            }
        }
        .padding(20)
        #if os(macOS)
        .frame(width: 520)
        #endif
    }

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
}
