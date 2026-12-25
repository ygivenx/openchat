import Foundation
import XCTest
@testable import OpenChatCore

final class ClientTests: XCTestCase {
    private func json(_ value: some Encodable) throws -> [String: Any] {
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
        return try XCTUnwrap(object as? [String: Any])
    }

    func testErrorsAreReadAsObjectOrText() {
        for event in [#"{"error":{"message":"no"}}"#, #"{"error":"no"}"#] {
            XCTAssertThrowsError(try OpenAIClient.parseSSEPayload(Data(event.utf8))) {
                XCTAssertEqual($0 as? OpenAIClientError, .api("no"))
            }
            XCTAssertEqual(OpenAIClient.errorMessage(from: Data(event.utf8)), "no")
        }
        XCTAssertEqual(OpenAIClient.errorMessage(from: Data()), "Request failed")
    }

    func testStreamLines() {
        func parse(_ line: String) -> OpenAIClient.StreamLine {
            OpenAIClient.parseLine(Data(line.utf8))
        }
        XCTAssertEqual(parse("data: {}\r"), .payload(Data("{}".utf8)))
        XCTAssertEqual(parse("data:[DONE]"), .done)
        XCTAssertEqual(parse(": ping"), .none)
        XCTAssertEqual(parse(""), .none)
    }

    func testToolCallFragmentsAreJoined() throws {
        var builder = ToolCallBuilder()
        for event in [
            #"{"index":1,"id":"b","function":{"name":"recall"}}"#,
            #"{"index":0,"id":"a","function":{"name":"web_","arguments":"{\"q"}}"#,
            #"{"index":0,"function":{"name":"search","arguments":"\":1}"}}"#,
        ] {
            builder.add(try JSONDecoder().decode(ToolCallDelta.self, from: Data(event.utf8)))
        }
        XCTAssertEqual(builder.calls(), [
            ToolCallParam(id: "a", function: .init(name: "web_search", arguments: #"{"q":1}"#)),
            ToolCallParam(id: "b", function: .init(name: "recall", arguments: "{}")),
        ])
    }

    func testToolCallsWithoutIndexStayApart() throws {
        var builder = ToolCallBuilder()
        for id in ["a", "b"] {
            let event = #"{"id":"\#(id)","function":{"name":"recall","arguments":"{}"}}"#
            builder.add(try JSONDecoder().decode(ToolCallDelta.self, from: Data(event.utf8)))
        }
        XCTAssertEqual(builder.calls().count, 2)
    }

    func testQuirksChangeTheRequest() throws {
        var quirks = RequestQuirks()
        func body() throws -> [String: Any] {
            try json(ChatCompletionRequest(
                model: "m", messages: [], maximumTokens: 5, tools: LocalTools.all, quirks: quirks
            ))
        }
        XCTAssertEqual(try body()["max_tokens"] as? Int, 5)
        XCTAssertNotNil(try body()["tools"])
        let tokens = OpenAIClientError.http(status: 400, message: "Use 'max_completion_tokens'.")
        XCTAssertTrue(quirks.learn(from: tokens))
        XCTAssertFalse(quirks.learn(from: tokens), "the same error must not cause a loop")
        XCTAssertTrue(quirks.learn(from: OpenAIClientError.http(
            status: 400, message: "m does not support tools"
        )))
        XCTAssertFalse(quirks.learn(from: OpenAIClientError.http(status: 500, message: "tool")))
        XCTAssertNil(try body()["max_tokens"])
        XCTAssertEqual(try body()["max_completion_tokens"] as? Int, 5)
        XCTAssertNil(try body()["tools"])
    }

    func testEndpoints() throws {
        func url(_ base: String) throws -> String {
            try OpenAIClient(baseURL: base, apiKey: "").endpoint("models").absoluteString
        }
        XCTAssertEqual(try url(" http://localhost:8000/v1// "), "http://localhost:8000/v1/models")
        for bad in ["", "localhost:8000", "ftp://example.com", "http://"] {
            XCTAssertThrowsError(try url(bad), bad)
        }
    }
}
