import Foundation

// MARK: - Request

struct APIImageURL: Encodable {
    let url: String
}

struct APIContentPart: Encodable {
    let type: String
    let text: String?
    let imageURL: APIImageURL?

    enum CodingKeys: String, CodingKey {
        case type, text
        case imageURL = "image_url"
    }

    static func text(_ value: String) -> Self {
        Self(type: "text", text: value, imageURL: nil)
    }

    static func image(data: Data, mimeType: String) -> Self {
        Self(
            type: "image_url",
            text: nil,
            imageURL: APIImageURL(
                url: "data:\(mimeType);base64,\(data.base64EncodedString())"
            )
        )
    }
}

struct ToolDef: Encodable {
    let type = "function"
    let function: FunctionDef

    struct FunctionDef: Encodable {
        let name: String
        let description: String
        let parameters: Params
    }

    struct Params: Encodable {
        let type = "object"
        let properties: [String: Prop]
        let required: [String]
    }

    struct Prop: Encodable {
        let type: String
        let description: String
    }

    private enum CodingKeys: String, CodingKey { case type, function }
}

enum APIMessageContent: Encodable {
    case text(String)
    case parts([APIContentPart])

    func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .text(let text): try value.encode(text)
        case .parts(let parts): try value.encode(parts)
        }
    }
}

struct ToolCallParam: Encodable, Equatable {
    let id: String
    let type = "function"
    let function: Function

    struct Function: Encodable, Equatable {
        let name: String
        let arguments: String
    }

    private enum CodingKeys: String, CodingKey { case id, type, function }
}

struct APIMessage: Encodable {
    let role: String
    let content: APIMessageContent?
    let toolCallID: String?
    let toolCalls: [ToolCallParam]?

    init(role: String, content: APIMessageContent) {
        self.role = role
        self.content = content
        toolCallID = nil
        toolCalls = nil
    }

    init(toolResult: String, toolCallID: String) {
        role = "tool"
        content = .text(toolResult)
        self.toolCallID = toolCallID
        toolCalls = nil
    }

    init(assistantText: String, toolCalls: [ToolCallParam]) {
        role = "assistant"
        content = assistantText.isEmpty ? nil : .text(assistantText)
        toolCallID = nil
        self.toolCalls = toolCalls
    }

    enum CodingKeys: String, CodingKey {
        case role, content
        case toolCallID = "tool_call_id"
        case toolCalls = "tool_calls"
    }
}

/// Fields that a server refused, so the same request can go out without them.
struct RequestQuirks: Equatable {
    /// Newer OpenAI models want `max_completion_tokens` in place of `max_tokens`.
    var usesNewTokenLimit = false
    var omitsStreamOptions = false
    var omitsTools = false

    /// Learns from an error. Returns false when another try would not help.
    mutating func learn(from error: Error) -> Bool {
        guard case OpenAIClientError.http(let status, let message) = error,
              [400, 404, 422].contains(status) else { return false }
        let before = self
        let text = message.lowercased()
        if text.contains("max_completion_tokens") {
            usesNewTokenLimit = true
        } else if text.contains("stream_options") {
            omitsStreamOptions = true
        } else if text.contains("tool") {
            omitsTools = true
        }
        return self != before
    }
}

struct ChatCompletionRequest: Encodable {
    let model: String
    let messages: [APIMessage]
    let maximumTokens: Int
    let tools: [ToolDef]
    let quirks: RequestQuirks

    enum CodingKeys: String, CodingKey {
        case model, messages, stream, tools
        case maxTokens = "max_tokens"
        case maxCompletionTokens = "max_completion_tokens"
        case streamOptions = "stream_options"
        case toolChoice = "tool_choice"
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(model, forKey: .model)
        try values.encode(messages, forKey: .messages)
        try values.encode(true, forKey: .stream)
        try values.encode(
            maximumTokens,
            forKey: quirks.usesNewTokenLimit ? .maxCompletionTokens : .maxTokens
        )
        if !quirks.omitsStreamOptions {
            try values.encode(["include_usage": true], forKey: .streamOptions)
        }
        if !quirks.omitsTools, !tools.isEmpty {
            try values.encode(tools, forKey: .tools)
            try values.encode("auto", forKey: .toolChoice)
        }
    }
}

// MARK: - Response

struct ChatStreamChunk {
    let content: String?
    let reasoning: String?
    let toolCalls: [ToolCallDelta]?
    let finishReason: String?
}

struct ToolCallDelta: Decodable {
    let index: Int?
    let id: String?
    let function: FunctionDelta?

    struct FunctionDelta: Decodable {
        let name: String?
        let arguments: String?
    }
}

/// Joins the fragments of tool calls that arrive over many stream events.
struct ToolCallBuilder {
    private struct Partial {
        var index: Int
        var id = ""
        var name = ""
        var arguments = ""
    }

    private var partials: [Partial] = []

    mutating func add(_ delta: ToolCallDelta) {
        let id = delta.id ?? ""
        let index: Int
        if let given = delta.index {
            index = given
        } else if let last = partials.last {
            // Some servers leave the index out. A new id then starts a new call.
            let isNew = !id.isEmpty && !last.id.isEmpty && last.id != id
            index = isNew ? last.index + 1 : last.index
        } else {
            index = 0
        }
        let position: Int
        if let found = partials.firstIndex(where: { $0.index == index }) {
            position = found
        } else {
            partials.append(Partial(index: index))
            position = partials.count - 1
        }
        if !id.isEmpty { partials[position].id = id }
        partials[position].name += delta.function?.name ?? ""
        partials[position].arguments += delta.function?.arguments ?? ""
    }

    func calls() -> [ToolCallParam] {
        partials.sorted { $0.index < $1.index }
            .filter { !$0.name.isEmpty }
            .map {
                ToolCallParam(
                    id: $0.id.isEmpty ? UUID().uuidString : $0.id,
                    function: .init(
                        name: $0.name,
                        arguments: $0.arguments.isEmpty ? "{}" : $0.arguments
                    )
                )
            }
    }
}

enum OpenAIClientError: LocalizedError, Equatable {
    case invalidBaseURL
    case invalidRequest
    case http(status: Int, message: String)
    case api(String)
    case invalidResponse
    case incomplete

    var errorDescription: String? {
        switch self {
        case .invalidBaseURL:
            return "Enter a valid API base URL including http:// or https://."
        case .invalidRequest:
            return "The request could not be encoded."
        case .http(let status, let message):
            return "HTTP \(status): \(message)"
        case .api(let message):
            return message
        case .invalidResponse:
            return "The API returned an invalid response."
        case .incomplete:
            return "The connection closed before the answer was complete."
        }
    }
}

// MARK: - Client

struct OpenAIClient {
    let baseURL: String
    let apiKey: String
    var session: URLSession = .shared

    func listModels() async throws -> [String] {
        var request = URLRequest(url: try endpoint("models"))
        authorize(&request)
        request.timeoutInterval = 15
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw OpenAIClientError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            throw OpenAIClientError.http(
                status: http.statusCode,
                message: Self.errorMessage(from: data)
            )
        }
        guard let list = try? JSONDecoder().decode(ModelList.self, from: data) else {
            throw OpenAIClientError.invalidResponse
        }
        return Set(list.data.map(\.id)).sorted()
    }

    /// Streams one answer. `quirks` remembers what the server refused for the next call.
    func streamChat(
        model: String,
        messages: [APIMessage],
        maximumTokens: Int,
        tools: [ToolDef] = [],
        quirks: inout RequestQuirks,
        onChunk: @MainActor (ChatStreamChunk) -> Void
    ) async throws {
        while true {
            let body = ChatCompletionRequest(
                model: model,
                messages: messages,
                maximumTokens: maximumTokens,
                tools: tools,
                quirks: quirks
            )
            do {
                return try await stream(body, onChunk: onChunk)
            } catch {
                guard quirks.learn(from: error) else { throw error }
            }
        }
    }

    private func stream(
        _ body: ChatCompletionRequest,
        onChunk: @MainActor (ChatStreamChunk) -> Void
    ) async throws {
        var request = URLRequest(url: try endpoint("chat/completions"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // Local models can think for minutes before the first token.
        request.timeoutInterval = 600
        authorize(&request)
        do {
            request.httpBody = try JSONEncoder().encode(body)
        } catch {
            throw OpenAIClientError.invalidRequest
        }

        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw OpenAIClientError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            var data = Data()
            for try await byte in bytes {
                data.append(byte)
                if data.count >= 64 * 1_024 { break }
            }
            throw OpenAIClientError.http(
                status: http.statusCode,
                message: Self.errorMessage(from: data)
            )
        }

        if http.mimeType == "application/json" {
            // The server ignored the request to stream and sent the whole answer.
            var data = Data()
            for try await byte in bytes { data.append(byte) }
            if let chunk = try Self.parseSSEPayload(data) { await onChunk(chunk) }
            return
        }

        // Lines are split by hand: `bytes.lines` also splits at characters such as
        // U+2028, which may stand inside a JSON string.
        var line = Data()
        var sawFinishReason = false
        for try await byte in bytes {
            guard byte == 0x0A else {
                line.append(byte)
                continue
            }
            try Task.checkCancellation()
            let event = Self.parseLine(line)
            line.removeAll(keepingCapacity: true)
            switch event {
            case .none: continue
            case .done: return
            case .payload(let data):
                guard let chunk = try Self.parseSSEPayload(data) else { continue }
                if chunk.finishReason != nil { sawFinishReason = true }
                await onChunk(chunk)
            }
        }
        try Task.checkCancellation()
        if case .payload(let data) = Self.parseLine(line),
           let chunk = try Self.parseSSEPayload(data) {
            if chunk.finishReason != nil { sawFinishReason = true }
            await onChunk(chunk)
        } else if case .done = Self.parseLine(line) {
            return
        }
        if !sawFinishReason { throw OpenAIClientError.incomplete }
    }

    enum StreamLine: Equatable {
        case none
        case payload(Data)
        case done
    }

    static func parseLine(_ line: Data) -> StreamLine {
        guard let text = String(data: line, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              text.hasPrefix("data:") else { return .none }
        let payload = text.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if payload == "[DONE]" { return .done }
        return payload.isEmpty ? .none : .payload(Data(payload.utf8))
    }

    static func parseSSEPayload(_ data: Data) throws -> ChatStreamChunk? {
        guard let envelope = try? JSONDecoder().decode(StreamEnvelope.self, from: data) else {
            throw OpenAIClientError.invalidResponse
        }
        if let error = envelope.error { throw OpenAIClientError.api(error.message) }
        guard let choice = envelope.choices?.first else { return nil }
        let delta = choice.delta ?? choice.message
        let reasoning = delta?.reasoning ?? delta?.reasoningContent
        if delta?.content == nil, reasoning == nil, delta?.toolCalls == nil,
           choice.finishReason == nil { return nil }
        return ChatStreamChunk(
            content: delta?.content,
            reasoning: reasoning,
            toolCalls: delta?.toolCalls,
            finishReason: choice.finishReason
        )
    }

    func endpoint(_ path: String) throws -> URL {
        var trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        guard let url = URL(string: trimmed + "/" + path),
              let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              let host = url.host, !host.isEmpty else {
            throw OpenAIClientError.invalidBaseURL
        }
        return url
    }

    private func authorize(_ request: inout URLRequest) {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
    }

    static func errorMessage(from data: Data) -> String {
        if let envelope = try? JSONDecoder().decode(ErrorEnvelope.self, from: data) {
            return envelope.error.message
        }
        let text = String(decoding: data, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "Request failed" : String(text.prefix(500))
    }
}

private struct ModelList: Decodable {
    struct Model: Decodable { let id: String }
    let data: [Model]
}

/// Servers send an error as an object with a message or as plain text.
private struct APIError: Decodable {
    let message: String

    private enum CodingKeys: String, CodingKey { case message }

    init(from decoder: Decoder) throws {
        if let text = try? decoder.singleValueContainer().decode(String.self) {
            message = text
        } else {
            message = try decoder.container(keyedBy: CodingKeys.self)
                .decode(String.self, forKey: .message)
        }
    }
}

private struct ErrorEnvelope: Decodable {
    let error: APIError
}

private struct StreamEnvelope: Decodable {
    struct Choice: Decodable {
        struct Delta: Decodable {
            let content: String?
            let reasoning: String?
            let reasoningContent: String?
            let toolCalls: [ToolCallDelta]?

            enum CodingKeys: String, CodingKey {
                case content, reasoning
                case reasoningContent = "reasoning_content"
                case toolCalls = "tool_calls"
            }
        }

        let delta: Delta?
        /// Used in place of `delta` when the answer is not streamed.
        let message: Delta?
        let finishReason: String?

        enum CodingKeys: String, CodingKey {
            case delta, message
            case finishReason = "finish_reason"
        }
    }

    let choices: [Choice]?
    let error: APIError?
}
