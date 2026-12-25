import Foundation
import XCTest
@testable import OpenChatCore

/// Answers requests from a list, in place of a server.
private final class StubServer: URLProtocol {
    struct Reply {
        var status = 200
        var type = "text/event-stream"
        var body: String
        /// Keeps the connection open after the body.
        var hangs = false
    }

    static let lock = NSLock()
    static var replies: [Reply] = []
    static var requests: [[String: Any]] = []

    static func session(_ replies: [Reply]) -> URLSession {
        self.replies = replies
        requests = []
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubServer.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        let body = request.httpBody ?? request.httpBodyStream.map(Self.read) ?? Data()
        let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any]
        Self.requests.append(object ?? [:])
        let reply = Self.replies.isEmpty ? Reply(status: 500, body: "") : Self.replies.removeFirst()
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: reply.status,
            httpVersion: nil,
            headerFields: ["Content-Type": reply.type]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.body.utf8))
        if !reply.hangs { client?.urlProtocolDidFinishLoading(self) }
    }

    private static func read(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 {
            data.append(contentsOf: buffer[..<count])
        }
        return data
    }
}

@MainActor
final class EngineTests: XCTestCase {
    private var store: ChatStore!
    private var engine: ChatEngine!
    private var chatID: UUID { store.selectedID! }
    private var messages: [ChatMessage] { store.selected!.messages }

    private func setUp(_ replies: [StubServer.Reply]) throws -> RequestOptions {
        let directory = try temporaryDirectory()
        store = ChatStore(baseDirectory: directory, defaults: temporaryDefaults())
        engine = ChatEngine(
            store: store,
            requests: ChatRequestController(),
            memory: MemoryStore(directory: directory)
        )
        return RequestOptions(
            client: OpenAIClient(
                baseURL: "http://stub/v1",
                apiKey: "",
                session: StubServer.session(replies)
            ),
            model: "m",
            style: .low,
            instructions: "Be kind",
            usesTools: true
        )
    }

    private func stream(_ deltas: String..., finish: String = "stop") -> StubServer.Reply {
        let events = deltas.map { #"data: {"choices":[{"delta":\#($0)}]}"# }
            + [#"data: {"choices":[{"delta":{},"finish_reason":"\#(finish)"}]}"#, "data: [DONE]"]
        return StubServer.Reply(body: events.joined(separator: "\n\n") + "\n\n")
    }

    private func wait(
        for condition: @escaping @MainActor () -> Bool,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        for _ in 0..<500 {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("timed out", file: file, line: line)
    }

    private func finish() async {
        await wait { !self.engine.requests.isActive(self.chatID) }
    }

    func testAnswerIsStreamedAndSaved() async throws {
        let options = try setUp([
            stream(#"{"reasoning_content":"hm"}"#, #"{"content":"Hé\u2028"}"#, #"{"content":"llo"}"#),
        ])
        try engine.send(text: "Hi there", image: nil, files: [], in: chatID, options: options)
        await finish()
        XCTAssertEqual(messages.map(\.role), ["user", "assistant"])
        XCTAssertEqual(messages.last?.text, "Hé\u{2028}llo")
        XCTAssertEqual(messages.last?.reasoning, "hm")
        XCTAssertNil(messages.last?.error)
        XCTAssertEqual(store.selected?.title, "Hi there")
        let sent = try XCTUnwrap(StubServer.requests.first?["messages"] as? [[String: Any]])
        XCTAssertEqual(sent.map { $0["role"] as? String }, ["system", "user"])
        XCTAssertEqual(sent.last?["content"] as? String, "Hi there\n\nPlease answer concisely.")
    }

    func testToolsRunAndTheirResultIsSent() async throws {
        let options = try setUp([
            stream(
                #"{"content":"Let me note that."}"#,
                #"{"tool_calls":[{"index":0,"id":"c1","function":{"name":"remember","arguments":"{\"text\":\"tea\"}"}}]}"#,
                finish: "tool_calls"
            ),
            stream(#"{"content":"Noted."}"#),
        ])
        try engine.send(text: "I like tea", image: nil, files: [], in: chatID, options: options)
        await finish()
        XCTAssertEqual(messages.last?.text, "Let me note that.\n\nNoted.")
        XCTAssertEqual(messages.last?.steps.map(\.result), ["Saved: tea"])
        let sent = try XCTUnwrap(StubServer.requests.last?["messages"] as? [[String: Any]])
        XCTAssertEqual(sent.suffix(2).map { $0["role"] as? String }, ["assistant", "tool"])
        XCTAssertEqual(sent.last?["tool_call_id"] as? String, "c1")
    }

    func testEndlessToolCallsEndInAnAnswer() async throws {
        let call = stream(
            #"{"tool_calls":[{"index":0,"id":"c","function":{"name":"recall","arguments":""}}]}"#,
            finish: "tool_calls"
        )
        let options = try setUp(
            Array(repeating: call, count: ChatEngine.maximumToolRounds)
                + [stream(#"{"content":"Done."}"#)]
        )
        try engine.send(text: "x", image: nil, files: [], in: chatID, options: options)
        await finish()
        XCTAssertEqual(messages.last?.text, "Done.")
        XCTAssertNil(StubServer.requests.last?["tools"])
    }

    func testRefusedFieldsAreLeftOutAndRemembered() async throws {
        let options = try setUp([
            .init(status: 400, type: "application/json",
                  body: #"{"error":{"message":"Use 'max_completion_tokens' instead."}}"#),
            stream(#"{"content":"one"}"#),
            stream(#"{"content":"two"}"#),
        ])
        try engine.send(text: "a", image: nil, files: [], in: chatID, options: options)
        await finish()
        XCTAssertEqual(messages.last?.text, "one")
        try engine.send(text: "b", image: nil, files: [], in: chatID, options: options)
        await finish()
        XCTAssertEqual(messages.last?.text, "two")
        XCTAssertEqual(StubServer.requests.count, 3)
    }

    func testAnAnswerThatIsNotStreamedIsRead() async throws {
        let options = try setUp([
            .init(type: "application/json",
                  body: #"{"choices":[{"message":{"content":"whole"},"finish_reason":"stop"}]}"#),
        ])
        try engine.send(text: "a", image: nil, files: [], in: chatID, options: options)
        await finish()
        XCTAssertEqual(messages.last?.text, "whole")
    }

    func testFailuresStayInTheChat() async throws {
        let options = try setUp([
            .init(status: 401, type: "application/json", body: #"{"error":{"message":"bad key"}}"#),
            .init(body: "data: {\"choices\":[{\"delta\":{\"content\":\"half\"}}]}\n\n"),
            stream(#"{"content":"good"}"#),
        ])
        try engine.send(text: "a", image: nil, files: [], in: chatID, options: options)
        await finish()
        XCTAssertEqual(messages.last?.error, "HTTP 401: bad key")
        engine.regenerate(messages.last!.id, in: chatID, options: options)
        await finish()
        XCTAssertEqual(messages.last?.text, "half")
        XCTAssertNotNil(messages.last?.error)
        engine.regenerate(messages.last!.id, in: chatID, options: options)
        await finish()
        XCTAssertEqual(messages.map(\.text), ["a", "good"])
        XCTAssertNil(messages.last?.error)
    }

    func testStopKeepsTheTextAndShowsNoError() async throws {
        var reply = StubServer.Reply(
            body: "data: {\"choices\":[{\"delta\":{\"content\":\"partial\"}}]}\n\n"
        )
        reply.hangs = true
        let options = try setUp([reply, .init(body: "", hangs: true)])
        try engine.send(text: "a", image: nil, files: [], in: chatID, options: options)
        await wait { self.messages.last?.text == "partial" }
        engine.stop(chatID)
        XCTAssertFalse(engine.requests.isActive(chatID))
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(messages.last?.text, "partial")
        XCTAssertNil(messages.last?.error)

        try engine.send(text: "b", image: nil, files: [], in: chatID, options: options)
        await wait { StubServer.requests.count == 2 }
        engine.stop(chatID)
        await wait { self.messages.count == 3 }
        XCTAssertEqual(messages.last?.text, "b", "an empty answer is removed")
    }

    func testEditAnswersAgainFromThatMessage() async throws {
        let options = try setUp([
            stream(#"{"content":"1"}"#), stream(#"{"content":"2"}"#), stream(#"{"content":"3"}"#),
        ])
        try engine.send(text: "a", image: nil, files: [], in: chatID, options: options)
        await finish()
        try engine.send(text: "b", image: nil, files: [], in: chatID, options: options)
        await finish()
        engine.edit(messages[0].id, text: "c", in: chatID, options: options)
        await finish()
        XCTAssertEqual(messages.map(\.text), ["c", "3"])
    }

    func testOnlyTheNewestImageIsSent() {
        var chat = ChatSession(title: "x")
        var old = ChatMessage(role: "user", text: "old")
        old.imageFilename = "a.jpg"
        var new = ChatMessage(role: "user", text: "", files: [.init(name: "f.txt", content: "data")])
        new.imageFilename = "b.jpg"
        chat.messages = [old, ChatMessage(role: "assistant", text: ""), new]
        let result = ChatEngine.apiMessages(
            for: chat, style: .medium, instructions: " ", imageData: { _ in Data([1]) }
        )
        XCTAssertEqual(result.count, 2)
        guard case .text(let first)? = result.first?.content,
              case .parts(let parts)? = result.last?.content else { return XCTFail("wrong form") }
        XCTAssertEqual(first, "old\n\n[An image was attached here earlier.]")
        XCTAssertEqual(parts.map(\.type), ["text", "image_url"])
        XCTAssertEqual(parts.first?.text, "[Attached file: f.txt]\ndata")
    }
}
