import Foundation
import XCTest
@testable import OpenChatCore

final class OpenChatCoreTests: XCTestCase {
    func testSSEErrorIsParsedWithoutChoices() throws {
        let data = Data(#"{"error":{"message":"model unavailable"}}"#.utf8)
        XCTAssertThrowsError(try OpenAIClient.parseSSEPayload(data)) { error in
            XCTAssertEqual(error as? OpenAIClientError, .api("model unavailable"))
        }
    }

    func testSSEReasoningCompatibilityFields() throws {
        let data = Data(
            #"{"choices":[{"delta":{"content":"answer","reasoning_content":"work"}}]}"#.utf8
        )
        let chunk = try OpenAIClient.parseSSEPayload(data)
        XCTAssertEqual(chunk?.content, "answer")
        XCTAssertEqual(chunk?.reasoning, "work")
    }

    @MainActor
    func testUpdatesUseSessionAndMessageIdentity() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("OpenChatTests-\(UUID().uuidString)", isDirectory: true)
        let defaults = UserDefaults(suiteName: "OpenChatTests-\(UUID().uuidString)")!
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ChatStore(baseDirectory: directory, defaults: defaults)
        let firstSession = try XCTUnwrap(store.selectedID)
        let firstMessage = ChatMessage(role: "assistant", text: "")
        XCTAssertTrue(store.append(firstMessage, to: firstSession))

        store.newChat(model: "other")
        XCTAssertTrue(
            store.updateMessage(sessionID: firstSession, messageID: firstMessage.id) {
                $0.text = "correct chat"
            }
        )

        XCTAssertEqual(
            store.session(firstSession)?.messages.first?.text,
            "correct chat"
        )
        XCTAssertTrue(store.selected?.messages.isEmpty == true)
    }

    @MainActor
    func testStaleSelectionFallsBackToExistingSession() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("OpenChatTests-\(UUID().uuidString)", isDirectory: true)
        let suite = "OpenChatTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.set(UUID().uuidString, forKey: "openchat.selectedID")
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }

        let store = ChatStore(baseDirectory: directory, defaults: defaults)
        XCTAssertNotNil(store.selected)
    }

    @MainActor
    func testReplacedRequestCannotClearNewRequestState() async {
        let controller = ChatRequestController()
        let sessionID = UUID()
        controller.start(sessionID: sessionID) {
            try? await Task.sleep(for: .milliseconds(100))
        }
        controller.start(sessionID: sessionID) {
            try? await Task.sleep(for: .seconds(1))
        }

        await Task.yield()
        XCTAssertTrue(controller.isActive(sessionID))
        controller.cancelAll()
    }

    @MainActor
    func testHistoryOfOlderVersionsIsRead() throws {
        let directory = try temporaryDirectory()
        let id = UUID()
        let old = """
        [{"id":"\(id)","title":"Old","createdAt":0,"updatedAt":1,"model":"m","messages":[
        {"id":"\(UUID())","role":"user","text":"hi","reasoning":"","timestamp":0,
        "imageBase64":"AQID"}]}]
        """
        try Data(old.utf8).write(to: directory.appendingPathComponent("history.json"))
        let store = ChatStore(baseDirectory: directory, defaults: temporaryDefaults())
        let chat = try XCTUnwrap(store.session(id))
        XCTAssertNil(store.persistenceError)
        XCTAssertEqual(chat.messages.first?.files, [])
        XCTAssertEqual(store.imageData(for: chat.messages[0]), Data([1, 2, 3]))
    }

    @MainActor
    func testChangesSurviveARestart() throws {
        let directory = try temporaryDirectory()
        let store = ChatStore(baseDirectory: directory, defaults: temporaryDefaults())
        let id = try XCTUnwrap(store.selectedID)
        store.newChat(model: "a")
        XCTAssertEqual(store.sessions.count, 1, "an empty chat is used again")
        var message = ChatMessage(role: "user", text: "  Hello there\nmore")
        message.steps = [ToolStep(id: "1", name: "recall", detail: "", result: "x")]
        store.append(message, to: id)
        store.togglePin(id)
        store.flush()

        let again = ChatStore(baseDirectory: directory, defaults: temporaryDefaults())
        let chat = try XCTUnwrap(again.session(id))
        XCTAssertEqual(chat.title, "Hello there")
        XCTAssertEqual(chat.isPinned, true)
        XCTAssertEqual(chat.messages.first?.steps, message.steps)
        XCTAssertTrue(chat.matches("there HELLO"))
        XCTAssertFalse(chat.matches("hello bye"))
    }

    @MainActor
    func testUnreadableHistoryIsKept() throws {
        let directory = try temporaryDirectory()
        try Data("{broken".utf8).write(to: directory.appendingPathComponent("history.json"))
        let store = ChatStore(baseDirectory: directory, defaults: temporaryDefaults())
        XCTAssertNotNil(store.persistenceError)
        store.flush()
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        let backup = try XCTUnwrap(names.first { $0.hasPrefix("history-corrupt") })
        let kept = try Data(contentsOf: directory.appendingPathComponent(backup))
        XCTAssertEqual(kept, Data("{broken".utf8))
    }
}
