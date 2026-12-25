import SwiftUI

struct MessageView: View, Equatable {
    struct Actions {
        let edit: () -> Void
        let regenerate: () -> Void
    }

    let message: ChatMessage
    let imageData: Data?
    /// Whether this answer is still being written.
    let isWriting: Bool
    /// Whether an answer is being written anywhere in this chat.
    let isBusy: Bool
    let isLast: Bool
    let actions: Actions

    @State private var showsReasoning = false

    /// Closures cannot be compared. Without this, every message would be drawn again
    /// for each word that arrives.
    nonisolated static func == (a: MessageView, b: MessageView) -> Bool {
        a.message == b.message && a.imageData == b.imageData
            && a.isWriting == b.isWriting && a.isBusy == b.isBusy
            && a.isLast == b.isLast
    }

    var body: some View {
        if message.role == "user" { userBody } else { assistantBody }
    }

    // MARK: - User

    private var userBody: some View {
        VStack(alignment: .trailing, spacing: 6) {
            if let image = imageData.flatMap(Image.init(data:)) {
                image.resizable().scaledToFit().frame(maxHeight: 240)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .accessibilityLabel("Attached image")
            }
            ForEach(Array(message.files.enumerated()), id: \.offset) { _, file in
                Label(file.name, systemImage: "doc.text")
                    .font(.caption)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Theme.surface, in: Capsule())
            }
            if !message.text.isEmpty {
                Text(message.text)
                    .font(.system(size: 14.5))
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12))
            }
            HStack(spacing: 14) {
                if !message.text.isEmpty { CopyButton(title: "Copy", text: message.text) }
                Button(action: actions.edit) { Label("Edit", systemImage: "pencil") }
                    .disabled(isBusy)
            }
            .modifier(ActionRow())
        }
        .padding(.leading, 40)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    // MARK: - Assistant

    private var assistantBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !message.reasoning.isEmpty { reasoning }
            ForEach(message.steps) { ToolStepView(step: $0) }
            if !message.text.isEmpty { MarkdownView(text: message.text) }
            if isWriting, message.text.isEmpty { ProgressView().controlSize(.small) }
            if let error = message.error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .textSelection(.enabled)
            }
            if !isWriting {
                HStack(spacing: 14) {
                    if !message.text.isEmpty { CopyButton(title: "Copy", text: message.text) }
                    // Trying an older answer again would delete the messages after it.
                    if isLast {
                        Button(action: actions.regenerate) {
                            Label("Try again", systemImage: "arrow.clockwise")
                        }
                    }
                }
                .modifier(ActionRow())
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var reasoning: some View {
        DisclosureGroup(isExpanded: $showsReasoning) {
            Text(message.reasoning)
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .lineSpacing(3)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 4)
        } label: {
            Text(isWriting && message.text.isEmpty ? "Thinking…" : "Model reasoning")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .tint(.secondary)
    }
}

private struct ActionRow: ViewModifier {
    func body(content: Content) -> some View {
        content
            .labelStyle(.titleAndIcon)
            .buttonStyle(.plain)
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}

/// One tool the model used, with what it got back.
private struct ToolStepView: View {
    let step: ToolStep
    @State private var isExpanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            Text(step.result ?? "Running…")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 4)
        } label: {
            HStack(spacing: 6) {
                if step.result == nil {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: icon)
                }
                Text(title).lineLimit(1).truncationMode(.middle)
            }
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
        }
        .tint(.secondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 8))
    }

    private var icon: String {
        switch step.name {
        case "web_search": return "magnifyingglass"
        case "web_fetch": return "globe"
        case "remember", "recall": return "brain"
        case "save_file": return "square.and.arrow.down"
        default: return "wrench"
        }
    }

    private var title: String {
        let name: String
        switch step.name {
        case "web_search": name = "Web search"
        case "web_fetch": name = "Web page"
        case "remember": name = "Remember"
        case "recall": name = "Read memory"
        case "save_file": name = "Save file"
        default: name = step.name
        }
        return step.detail.isEmpty ? name : "\(name): \(step.detail)"
    }
}
