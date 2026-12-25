import Foundation

struct SavedConnection: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var baseURL: String
    var model: String
}

/// Where API keys are kept. Tests use their own.
protocol KeyStorage {
    func load(_ id: UUID) -> String
    func save(_ key: String, for id: UUID)
    func delete(_ id: UUID)
    /// The single key that versions without connections used.
    func loadLegacyKey() -> String
}

@MainActor
final class AppSettings: ObservableObject {
    enum ModelList: Equatable {
        case loading
        case loaded([String])
        case failed(String)
    }

    static let defaultModel = "gpt-4o"

    @Published var connections: [SavedConnection] {
        didSet { saveConnections() }
    }
    /// The server that new chats use.
    @Published private(set) var activeConnectionID: UUID {
        didSet { defaults.set(activeConnectionID.uuidString, forKey: "activeConnectionID") }
    }
    @Published var style: ResponseStyle {
        didSet { defaults.set(style.rawValue, forKey: "thinking") }
    }
    @Published var instructions: String {
        didSet { defaults.set(instructions, forKey: "instructions") }
    }
    @Published var usesTools: Bool {
        didSet { defaults.set(usesTools, forKey: "usesTools") }
    }
    /// Models are kept for each server, so a slow answer cannot end up under another one.
    @Published private(set) var modelLists: [UUID: ModelList] = [:]
    @Published private var keys: [UUID: String] = [:]

    private let defaults: UserDefaults
    private let keyStorage: KeyStorage
    private var fetches: [UUID: UUID] = [:]

    init(defaults: UserDefaults = .standard, keyStorage: KeyStorage = KeychainStorage()) {
        self.defaults = defaults
        self.keyStorage = keyStorage
        style = defaults.string(forKey: "thinking").flatMap(ResponseStyle.init) ?? .medium
        instructions = defaults.string(forKey: "instructions") ?? ""
        usesTools = defaults.object(forKey: "usesTools") as? Bool ?? true

        let saved = defaults.data(forKey: "connections")
            .flatMap { try? JSONDecoder().decode([SavedConnection].self, from: $0) } ?? []
        let isFirstRun = saved.isEmpty
        let list = isFirstRun
            ? [SavedConnection(
                name: "Default",
                baseURL: defaults.string(forKey: "baseURL") ?? "https://api.openai.com/v1",
                model: defaults.string(forKey: "model") ?? Self.defaultModel
            )]
            : saved
        connections = list
        let activeID = defaults.string(forKey: "activeConnectionID").flatMap(UUID.init)
        activeConnectionID = list.first { $0.id == activeID }?.id ?? list[0].id

        for connection in list { keys[connection.id] = keyStorage.load(connection.id) }
        if isFirstRun {
            let legacy = keyStorage.loadLegacyKey()
            if !legacy.isEmpty { setAPIKey(legacy, for: list[0].id) }
            saveConnections()
            defaults.set(activeConnectionID.uuidString, forKey: "activeConnectionID")
        }
    }

    // MARK: - Connections

    var active: SavedConnection {
        connection(activeConnectionID) ?? connections[0]
    }

    func connection(_ id: UUID?) -> SavedConnection? {
        connections.first { $0.id == id }
    }

    /// The server a chat talks to. Falls back to the active one if its own was deleted.
    func connection(for session: ChatSession?) -> SavedConnection {
        connection(session?.connectionID) ?? active
    }

    /// The model a chat talks to.
    func model(for session: ChatSession?) -> String {
        guard let session, !session.model.isEmpty,
              session.connectionID == nil || connection(session.connectionID) != nil else {
            return connection(for: session).model
        }
        return session.model
    }

    func select(_ id: UUID) {
        guard connection(id) != nil else { return }
        activeConnectionID = id
        if case .loaded = modelLists[id] { return }
        fetchModels(for: id)
    }

    @discardableResult
    func addConnection() -> UUID {
        var name = "Connection"
        var number = 2
        while connections.contains(where: { $0.name == name }) {
            name = "Connection \(number)"
            number += 1
        }
        let new = SavedConnection(name: name, baseURL: "http://localhost:11434/v1", model: "")
        connections.append(new)
        activeConnectionID = new.id
        return new.id
    }

    func duplicate(_ id: UUID) {
        guard let source = connection(id) else { return }
        let copy = SavedConnection(
            name: source.name + " Copy",
            baseURL: source.baseURL,
            model: source.model
        )
        connections.append(copy)
        setAPIKey(apiKey(for: id), for: copy.id)
    }

    /// Deletes a connection and its key. The last one stays.
    func delete(_ id: UUID) {
        guard connections.count > 1, connection(id) != nil else { return }
        connections.removeAll { $0.id == id }
        keys[id] = nil
        modelLists[id] = nil
        fetches[id] = nil
        keyStorage.delete(id)
        if activeConnectionID == id { select(connections[0].id) }
    }

    func update(_ id: UUID, _ change: (inout SavedConnection) -> Void) {
        guard let index = connections.firstIndex(where: { $0.id == id }) else { return }
        let oldURL = connections[index].baseURL
        change(&connections[index])
        if connections[index].baseURL != oldURL {
            modelLists[id] = nil
            fetches[id] = nil
        }
    }

    func apiKey(for id: UUID) -> String { keys[id] ?? "" }

    func setAPIKey(_ key: String, for id: UUID) {
        guard key != apiKey(for: id) else { return }
        keys[id] = key
        keyStorage.save(key, for: id)
    }

    private func saveConnections() {
        if let data = try? JSONEncoder().encode(connections) {
            defaults.set(data, forKey: "connections")
        }
    }

    // MARK: - Models

    func models(for id: UUID) -> [String] {
        if case .loaded(let models) = modelLists[id] { return models }
        return []
    }

    func client(for id: UUID) -> OpenAIClient {
        OpenAIClient(baseURL: connection(id)?.baseURL ?? "", apiKey: apiKey(for: id))
    }

    func fetchModels(for id: UUID) {
        guard connection(id) != nil else { return }
        let fetch = UUID()
        fetches[id] = fetch
        modelLists[id] = .loading
        let client = client(for: id)
        Task {
            let result: ModelList
            do {
                result = .loaded(try await client.listModels())
            } catch {
                result = .failed(error.localizedDescription)
            }
            // A newer request, or a changed address, makes this answer out of date.
            guard fetches[id] == fetch else { return }
            receive(result, for: id)
        }
    }

    func receive(_ result: ModelList, for id: UUID) {
        modelLists[id] = result
        // Some servers leave models out of their list, so a model the user typed stays.
        // Only the model of the first run is replaced.
        if case .loaded(let models) = result, let first = models.first,
           let model = connection(id)?.model, !models.contains(model),
           model.isEmpty || model == Self.defaultModel {
            update(id) { $0.model = first }
        }
    }

    func requestOptions(for session: ChatSession?) -> RequestOptions {
        RequestOptions(
            client: client(for: connection(for: session).id),
            model: model(for: session),
            style: style,
            instructions: instructions,
            usesTools: usesTools
        )
    }
}
