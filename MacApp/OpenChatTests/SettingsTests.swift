import Foundation
import XCTest
@testable import OpenChatCore

private final class TestKeys: KeyStorage {
    var keys: [UUID: String] = [:]
    var legacy = ""

    func load(_ id: UUID) -> String { keys[id] ?? "" }
    func save(_ key: String, for id: UUID) { keys[id] = key }
    func delete(_ id: UUID) { keys[id] = nil }
    func loadLegacyKey() -> String { legacy }
}

@MainActor
final class SettingsTests: XCTestCase {
    func testSettingsOfTheFirstVersionAreTakenOver() {
        let defaults = temporaryDefaults()
        defaults.set("http://old/v1", forKey: "baseURL")
        defaults.set("old-model", forKey: "model")
        let keys = TestKeys()
        keys.legacy = "secret"
        let settings = AppSettings(defaults: defaults, keyStorage: keys)
        XCTAssertEqual(settings.active.baseURL, "http://old/v1")
        XCTAssertEqual(settings.active.model, "old-model")
        XCTAssertEqual(settings.apiKey(for: settings.active.id), "secret")

        let again = AppSettings(defaults: defaults, keyStorage: keys)
        XCTAssertEqual(again.connections, settings.connections)
        XCTAssertEqual(again.apiKey(for: again.active.id), "secret")
    }

    func testConnectionsKeepTheirOwnKeyAndModels() {
        let keys = TestKeys()
        let settings = AppSettings(defaults: temporaryDefaults(), keyStorage: keys)
        let first = settings.active.id
        settings.setAPIKey("one", for: first)
        let second = settings.addConnection()
        XCTAssertEqual(settings.apiKey(for: second), "")
        settings.receive(.loaded(["a", "b"]), for: second)
        XCTAssertEqual(settings.connection(second)?.model, "a")
        XCTAssertEqual(settings.connection(first)?.model, "gpt-4o")
        XCTAssertEqual(settings.models(for: first), [])
        settings.update(second) { $0.model = "typed" }
        settings.receive(.loaded(["a", "b"]), for: second)
        XCTAssertEqual(settings.connection(second)?.model, "typed")

        settings.update(second) { $0.baseURL = "http://other/v1" }
        XCTAssertEqual(settings.models(for: second), [])
        settings.delete(second)
        XCTAssertEqual(settings.active.id, first)
        settings.delete(first)
        XCTAssertEqual(settings.connections.count, 1)
    }

    func testAChatStaysWithItsServer() {
        let settings = AppSettings(defaults: temporaryDefaults(), keyStorage: TestKeys())
        let first = settings.active.id
        let second = settings.addConnection()
        var chat = ChatSession(title: "x", model: "m", connectionID: first)
        XCTAssertEqual(settings.active.id, second)
        XCTAssertEqual(settings.requestOptions(for: chat).client.baseURL, "https://api.openai.com/v1")
        XCTAssertEqual(settings.model(for: chat), "m")
        chat.connectionID = UUID()
        XCTAssertEqual(settings.connection(for: chat).id, second)
        XCTAssertEqual(settings.model(for: chat), "", "its model belongs to a deleted server")
    }
}
