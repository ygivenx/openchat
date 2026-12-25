import Foundation

/// How long and how careful an answer should be. The raw values are stored in settings.
enum ResponseStyle: String, CaseIterable, Identifiable {
    case low, medium, high

    var id: Self { self }

    var label: String {
        switch self {
        case .low: return "Fast"
        case .medium: return "Balanced"
        case .high: return "Deep"
        }
    }

    var maximumTokens: Int {
        switch self {
        case .low: return 1_024
        case .medium: return 4_096
        case .high: return 8_192
        }
    }

    var instruction: String? {
        switch self {
        case .low: return "Please answer concisely."
        case .medium: return nil
        case .high: return "Please give a careful, thorough answer."
        }
    }
}

/// What a request needs to know about the chosen server and preferences.
struct RequestOptions {
    let client: OpenAIClient
    let model: String
    let style: ResponseStyle
    let instructions: String
    let usesTools: Bool
}

/// Sends messages and writes the answers into the store. Used by the Mac and iOS apps.
@MainActor
final class ChatEngine {
    static let maximumToolRounds = 5
    /// How much of an attached file is sent along.
    nonisolated static let maximumFileCharacters = 100_000

    let store: ChatStore
    let requests: ChatRequestController
    private let memory: MemoryStore
    /// Shows a save dialog. Set by the app.
    var saveFile: LocalTools.SaveFile = { _, _ in false }
    /// What each server and model refused, so it is not sent again.
    private var quirks: [String: RequestQuirks] = [:]

    init(store: ChatStore, requests: ChatRequestController, memory: MemoryStore = .shared) {
        self.store = store
        self.requests = requests
        self.memory = memory
    }

    // MARK: - Actions

    func send(
        text: String,
        image: PreparedImage?,
        files: [AttachedFile],
        in sessionID: UUID,
        options: RequestOptions
    ) throws {
        let message = ChatMessage(role: "user", text: text, files: files)
        guard store.append(message, to: sessionID) else { return }
        if let image {
            do {
                try store.attachImage(image, to: message.id, in: sessionID)
            } catch {
                store.removeMessage(sessionID: sessionID, messageID: message.id)
                throw error
            }
        }
        start(in: sessionID, options: options)
    }

    /// Replaces an answer, and all that follows it, with a new one.
    func regenerate(_ messageID: UUID, in sessionID: UUID, options: RequestOptions) {
        requests.cancel(sessionID: sessionID)
        store.truncate(sessionID: sessionID, at: messageID, keeping: false)
        start(in: sessionID, options: options)
    }

    /// Changes a message of the user and answers it again.
    func edit(_ messageID: UUID, text: String, in sessionID: UUID, options: RequestOptions) {
        requests.cancel(sessionID: sessionID)
        store.truncate(sessionID: sessionID, at: messageID, keeping: true)
        store.updateMessage(sessionID: sessionID, messageID: messageID) { $0.text = text }
        start(in: sessionID, options: options)
    }

    func stop(_ sessionID: UUID) {
        requests.cancel(sessionID: sessionID)
    }

    // MARK: - Request

    private func start(in sessionID: UUID, options: RequestOptions) {
        guard let session = store.session(sessionID),
              session.messages.last?.role == "user" else { return }
        let messages = Self.apiMessages(
            for: session,
            style: options.style,
            instructions: options.instructions,
            imageData: store.imageData
        )
        let answer = ChatMessage(role: "assistant", text: "")
        store.append(answer, to: sessionID)
        requests.start(sessionID: sessionID) { [weak self] in
            await self?.run(messages, answerID: answer.id, sessionID: sessionID, options: options)
        }
    }

    private func run(
        _ messages: [APIMessage],
        answerID: UUID,
        sessionID: UUID,
        options: RequestOptions
    ) async {
        func update(_ change: (inout ChatMessage) -> Void) {
            store.updateMessage(sessionID: sessionID, messageID: answerID, change)
        }
        do {
            try await answer(messages, options: options, update: update)
        } catch {
            // A stopped URLSession task reports its own error, not CancellationError.
            if !Task.isCancelled, !(error is CancellationError) {
                update { $0.error = error.localizedDescription }
            }
        }
        // A tool that was stopped halfway has no result.
        update { message in
            for index in message.steps.indices where message.steps[index].result == nil {
                message.steps[index].result = "Stopped."
            }
        }
        let message = store.session(sessionID)?.messages.first { $0.id == answerID }
        if message?.isBlank == true {
            if Task.isCancelled {
                store.removeMessage(sessionID: sessionID, messageID: answerID)
            } else {
                update { $0.error = "The model sent an empty answer." }
            }
        }
    }

    /// Streams an answer, runs the tools it asks for, and goes on until it is complete.
    private func answer(
        _ start: [APIMessage],
        options: RequestOptions,
        update: @MainActor (@MainActor (inout ChatMessage) -> Void) -> Void
    ) async throws {
        var messages = start
        let key = options.client.baseURL + "\n" + options.model
        var known = quirks[key] ?? RequestQuirks()
        defer { quirks[key] = known }

        var wroteText = false
        for round in 0...Self.maximumToolRounds {
            // The last round has no tools, so it has to end in an answer.
            let tools = options.usesTools && round < Self.maximumToolRounds ? LocalTools.all : []
            var builder = ToolCallBuilder()
            var text = ""
            var pendingText = ""
            var pendingReasoning = ""
            var finishReason: String?
            var lastFlush = Date.distantPast

            // Each change draws the window again, so changes are gathered for a moment.
            func flush() {
                lastFlush = Date()
                guard !pendingText.isEmpty || !pendingReasoning.isEmpty else { return }
                update {
                    $0.text += pendingText
                    $0.reasoning += pendingReasoning
                }
                pendingText = ""
                pendingReasoning = ""
            }

            do {
                try await options.client.streamChat(
                    model: options.model,
                    messages: messages,
                    maximumTokens: options.style.maximumTokens,
                    tools: tools,
                    quirks: &known
                ) { chunk in
                    if let content = chunk.content, !content.isEmpty {
                        // Text before and after a tool call are separate paragraphs.
                        if text.isEmpty, wroteText { pendingText += "\n\n" }
                        text += content
                        pendingText += content
                    }
                    pendingReasoning += chunk.reasoning ?? ""
                    chunk.toolCalls?.forEach { builder.add($0) }
                    finishReason = chunk.finishReason ?? finishReason
                    if Date().timeIntervalSince(lastFlush) >= 0.05 { flush() }
                }
            } catch {
                flush()
                throw error
            }
            flush()
            wroteText = wroteText || !text.isEmpty

            if finishReason == "length" {
                update {
                    $0.error = "The answer reached the length limit of the "
                        + "\(options.style.label) setting."
                }
                return
            }
            let calls = builder.calls()
            if calls.isEmpty || tools.isEmpty { return }

            messages.append(APIMessage(assistantText: text, toolCalls: calls))
            for call in calls {
                let arguments = LocalTools.arguments(call.function.arguments)
                let step = ToolStep(
                    id: UUID().uuidString,
                    name: call.function.name,
                    detail: LocalTools.detail(name: call.function.name, arguments: arguments)
                )
                update { $0.steps.append(step) }
                let result = try await LocalTools.dispatch(
                    name: call.function.name,
                    arguments: arguments,
                    memory: memory,
                    saveFile: saveFile
                )
                try Task.checkCancellation()
                update { message in
                    guard let index = message.steps.firstIndex(where: { $0.id == step.id }) else {
                        return
                    }
                    message.steps[index].result = result
                }
                messages.append(APIMessage(toolResult: result, toolCallID: call.id))
            }
        }
    }

    /// Builds the messages of a request. Only the newest message of the user keeps its
    /// image, so images are not sent again with every turn.
    static func apiMessages(
        for session: ChatSession,
        style: ResponseStyle,
        instructions: String,
        imageData: (ChatMessage) -> Data?
    ) -> [APIMessage] {
        var result: [APIMessage] = []
        let instructions = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        if !instructions.isEmpty {
            result.append(APIMessage(role: "system", content: .text(instructions)))
        }
        let newest = session.messages.last { $0.role == "user" }?.id
        for message in session.messages {
            if message.role == "assistant" {
                if !message.text.isEmpty {
                    result.append(APIMessage(role: "assistant", content: .text(message.text)))
                }
                continue
            }
            guard message.role == "user" else { continue }
            var sections = message.text.isEmpty ? [] : [message.text]
            for file in message.files {
                sections.append("[Attached file: \(file.name)]\n\(file.content)")
            }
            var image: Data?
            if message.id == newest {
                image = imageData(message)
                if let instruction = style.instruction { sections.append(instruction) }
            } else if message.imageFilename != nil {
                sections.append("[An image was attached here earlier.]")
            }
            let text = sections.joined(separator: "\n\n")
            if let image {
                var parts = text.isEmpty ? [] : [APIContentPart.text(text)]
                parts.append(.image(data: image, mimeType: message.imageMimeType ?? "image/jpeg"))
                result.append(APIMessage(role: "user", content: .parts(parts)))
            } else if !text.isEmpty {
                result.append(APIMessage(role: "user", content: .text(text)))
            }
        }
        return result
    }
}
