import Foundation

struct AttachedFile: Codable, Equatable {
    let name: String
    let content: String
}

/// One tool the model used while it wrote an answer.
struct ToolStep: Identifiable, Codable, Equatable {
    let id: String
    let name: String
    let detail: String
    /// `nil` while the tool runs.
    var result: String?
}

struct ChatMessage: Identifiable, Codable, Equatable {
    var id = UUID()
    var role: String
    var text: String
    var reasoning: String = ""
    var imageFilename: String?
    var imageMimeType: String?
    var timestamp = Date()
    var files: [AttachedFile] = []
    var steps: [ToolStep] = []
    /// Why this answer failed.
    var error: String?

    // Read old history files, but never write large images inline again.
    var legacyImageBase64: String?

    enum CodingKeys: String, CodingKey {
        case id, role, text, reasoning, imageFilename, imageMimeType, timestamp
        case files, steps, error
        case legacyImageBase64 = "imageBase64"
    }

    init(
        id: UUID = UUID(),
        role: String,
        text: String,
        reasoning: String = "",
        imageFilename: String? = nil,
        imageMimeType: String? = nil,
        timestamp: Date = Date(),
        files: [AttachedFile] = []
    ) {
        self.id = id
        self.role = role
        self.text = text
        self.reasoning = reasoning
        self.imageFilename = imageFilename
        self.imageMimeType = imageMimeType
        self.timestamp = timestamp
        self.files = files
    }

    /// Fields that older versions did not write are optional.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        role = try values.decode(String.self, forKey: .role)
        text = try values.decode(String.self, forKey: .text)
        reasoning = try values.decodeIfPresent(String.self, forKey: .reasoning) ?? ""
        imageFilename = try values.decodeIfPresent(String.self, forKey: .imageFilename)
        imageMimeType = try values.decodeIfPresent(String.self, forKey: .imageMimeType)
        timestamp = try values.decodeIfPresent(Date.self, forKey: .timestamp) ?? Date()
        files = try values.decodeIfPresent([AttachedFile].self, forKey: .files) ?? []
        steps = try values.decodeIfPresent([ToolStep].self, forKey: .steps) ?? []
        error = try values.decodeIfPresent(String.self, forKey: .error)
        legacyImageBase64 = try values.decodeIfPresent(String.self, forKey: .legacyImageBase64)
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id)
        try values.encode(role, forKey: .role)
        try values.encode(text, forKey: .text)
        try values.encode(reasoning, forKey: .reasoning)
        try values.encodeIfPresent(imageFilename, forKey: .imageFilename)
        try values.encodeIfPresent(imageMimeType, forKey: .imageMimeType)
        try values.encode(timestamp, forKey: .timestamp)
        if !files.isEmpty { try values.encode(files, forKey: .files) }
        if !steps.isEmpty { try values.encode(steps, forKey: .steps) }
        try values.encodeIfPresent(error, forKey: .error)
        // Only set when the image could not be moved to a file. Do not lose it.
        try values.encodeIfPresent(legacyImageBase64, forKey: .legacyImageBase64)
    }

    var isBlank: Bool {
        text.isEmpty && reasoning.isEmpty && steps.isEmpty && error == nil
    }
}

struct ChatSession: Identifiable, Codable, Equatable {
    static let untitled = "New chat"

    var id = UUID()
    var title: String
    var createdAt = Date()
    var updatedAt = Date()
    var messages: [ChatMessage] = []
    var model: String = ""
    /// The server this chat uses. `nil` means the active one.
    var connectionID: UUID?
    var isPinned: Bool?

    /// Whether every word of a query is in the title or in a message.
    func matches(_ query: String) -> Bool {
        query.split(whereSeparator: \.isWhitespace).allSatisfy { word in
            title.localizedCaseInsensitiveContains(word)
                || messages.contains { $0.text.localizedCaseInsensitiveContains(word) }
        }
    }

    var markdown: String {
        var parts = ["# \(title)"]
        for message in messages {
            parts.append(message.role == "user" ? "## You" : "## Assistant")
            if message.imageFilename != nil { parts.append("*Attached image*") }
            parts += message.files.map { "*Attached file: \($0.name)*" }
            if !message.text.isEmpty { parts.append(message.text) }
        }
        return parts.joined(separator: "\n\n") + "\n"
    }

    static func title(for message: ChatMessage) -> String {
        let line = message.text.split(whereSeparator: \.isNewline).lazy
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty }
        guard let line else { return message.files.first?.name ?? "Image" }
        return line.count > 48 ? String(line.prefix(48)) + "…" : line
    }
}

@MainActor
final class ChatStore: ObservableObject {
    @Published private(set) var sessions: [ChatSession] = []
    @Published var selectedID: UUID? {
        didSet { saveSelection() }
    }
    /// What went wrong when the history was opened. Stays until the app is closed.
    @Published private(set) var loadError: String?
    @Published private(set) var saveError: String?

    var persistenceError: String? { saveError ?? loadError }

    var selected: ChatSession? {
        sessions.first(where: { $0.id == selectedID })
    }

    private let baseDirectory: URL
    private let historyURL: URL
    private let mediaDirectory: URL
    private let defaults: UserDefaults
    private let selectionKey = "openchat.selectedID"
    private var saveTask: Task<Void, Never>?
    private var canSave = true
    private let images = NSCache<NSString, NSData>()
    /// Encodes and writes in order, away from the main thread.
    private let writer = DispatchQueue(label: "com.h200.openchat.history", qos: .utility)

    nonisolated static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("OpenChat", isDirectory: true)
    }

    init(baseDirectory: URL? = nil, defaults: UserDefaults = .standard) {
        let directory = baseDirectory ?? Self.defaultDirectory
        self.baseDirectory = directory
        self.historyURL = directory.appendingPathComponent("history.json")
        self.mediaDirectory = directory.appendingPathComponent("Media", isDirectory: true)
        self.defaults = defaults
        createDirectories()
        load()
    }

    /// Opens a new chat. An empty one that is already there is used again.
    func newChat(model: String = "", connectionID: UUID? = nil) {
        if let empty = sessions.first(where: {
            $0.messages.isEmpty && $0.title == ChatSession.untitled
        }) {
            updateSession(empty.id) {
                $0.model = model
                $0.connectionID = connectionID
            }
            selectedID = empty.id
            return
        }
        let session = ChatSession(
            title: ChatSession.untitled,
            model: model,
            connectionID: connectionID
        )
        sessions.insert(session, at: 0)
        selectedID = session.id
        scheduleSave()
    }

    func delete(_ id: UUID) {
        guard let chat = session(id) else { return }
        chat.messages.forEach(removeMedia)
        sessions.removeAll { $0.id == id }
        if selectedID == id { selectedID = sessions.first?.id }
        if sessions.isEmpty { newChat() } else { scheduleSave() }
    }

    func session(_ id: UUID) -> ChatSession? {
        sessions.first(where: { $0.id == id })
    }

    func setModel(_ model: String, connectionID: UUID?, for sessionID: UUID) {
        updateSession(sessionID) {
            $0.model = model
            $0.connectionID = connectionID
        }
    }

    func rename(_ id: UUID, to title: String) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        updateSession(id, touch: false) { $0.title = title }
    }

    func togglePin(_ id: UUID) {
        updateSession(id, touch: false) { $0.isPinned = $0.isPinned == true ? nil : true }
    }

    /// Removes the messages after one, and that one too unless it is kept.
    func truncate(sessionID: UUID, at messageID: UUID, keeping: Bool) {
        updateSession(sessionID) { chat in
            guard let index = chat.messages.firstIndex(where: { $0.id == messageID }) else {
                return
            }
            let end = keeping ? index + 1 : index
            chat.messages[end...].forEach(removeMedia)
            chat.messages.removeSubrange(end...)
        }
    }

    @discardableResult
    func append(_ message: ChatMessage, to sessionID: UUID) -> Bool {
        updateSession(sessionID) { $0.messages.append(message) }
    }

    @discardableResult
    func updateMessage(
        sessionID: UUID,
        messageID: UUID,
        _ mutate: (inout ChatMessage) -> Void
    ) -> Bool {
        updateSession(sessionID) { chat in
            guard let index = chat.messages.firstIndex(where: { $0.id == messageID }) else { return }
            mutate(&chat.messages[index])
        }
    }

    func removeMessage(sessionID: UUID, messageID: UUID) {
        updateSession(sessionID) { chat in
            guard let message = chat.messages.first(where: { $0.id == messageID }) else { return }
            removeMedia(for: message)
            chat.messages.removeAll { $0.id == messageID }
        }
    }

    func attachImage(_ image: PreparedImage, to messageID: UUID, in sessionID: UUID) throws {
        let filename = "\(UUID().uuidString).jpg"
        let url = mediaDirectory.appendingPathComponent(filename)
        try image.data.write(to: url, options: [.atomic, .completeFileProtection])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        updateMessage(sessionID: sessionID, messageID: messageID) {
            $0.imageFilename = filename
            $0.imageMimeType = image.mimeType
        }
    }

    func imageData(for message: ChatMessage) -> Data? {
        guard let filename = message.imageFilename else { return nil }
        // Views ask for this each time they are drawn.
        if let cached = images.object(forKey: filename as NSString) { return cached as Data }
        guard let data = try? Data(
            contentsOf: mediaDirectory.appendingPathComponent(filename)
        ) else { return nil }
        images.setObject(data as NSData, forKey: filename as NSString, cost: data.count)
        return data
    }

    func flush() {
        saveTask?.cancel()
        saveTask = nil
        saveNow()
        writer.sync {}
    }

    @discardableResult
    private func updateSession(
        _ id: UUID,
        touch: Bool = true,
        _ mutate: (inout ChatSession) -> Void
    ) -> Bool {
        guard let index = sessions.firstIndex(where: { $0.id == id }) else { return false }
        mutate(&sessions[index])
        if touch { sessions[index].updatedAt = Date() }
        if sessions[index].title == ChatSession.untitled,
           let first = sessions[index].messages.first(where: { $0.role == "user" }) {
            sessions[index].title = ChatSession.title(for: first)
        }
        scheduleSave()
        return true
    }

    private func createDirectories() {
        do {
            try FileManager.default.createDirectory(
                at: mediaDirectory,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        } catch {
            loadError = "Unable to create chat storage: \(error.localizedDescription)"
        }
    }

    private func load() {
        if FileManager.default.fileExists(atPath: historyURL.path) {
            do {
                let data = try Data(contentsOf: historyURL)
                do {
                    sessions = try JSONDecoder().decode([ChatSession].self, from: data)
                    migrateInlineImages()
                } catch {
                    let backup = baseDirectory.appendingPathComponent(
                        "history-corrupt-\(Int(Date().timeIntervalSince1970)).json"
                    )
                    try FileManager.default.moveItem(at: historyURL, to: backup)
                    loadError = "Unreadable history was moved to \(backup.lastPathComponent)."
                }
            } catch {
                // The file may be fine, so it must not be replaced with an empty history.
                canSave = false
                loadError = "Chat history could not be opened, so new chats are not saved: "
                    + error.localizedDescription
            }
        }

        if let value = defaults.string(forKey: selectionKey) {
            selectedID = UUID(uuidString: value)
        }
        if sessions.isEmpty {
            newChat()
        } else if selectedID == nil || selectedID.flatMap(session) == nil {
            selectedID = sessions.first?.id
        }
    }

    private func migrateInlineImages() {
        var changed = false
        for sessionIndex in sessions.indices {
            for messageIndex in sessions[sessionIndex].messages.indices {
                var message = sessions[sessionIndex].messages[messageIndex]
                guard message.imageFilename == nil,
                      let encoded = message.legacyImageBase64,
                      let data = Data(base64Encoded: encoded) else { continue }
                let filename = "\(message.id.uuidString)-legacy.jpg"
                do {
                    try data.write(
                        to: mediaDirectory.appendingPathComponent(filename),
                        options: [.atomic, .completeFileProtection]
                    )
                    message.imageFilename = filename
                    message.imageMimeType = "image/jpeg"
                    message.legacyImageBase64 = nil
                    sessions[sessionIndex].messages[messageIndex] = message
                    changed = true
                } catch {
                    loadError = "An older image could not be migrated: \(error.localizedDescription)"
                }
            }
        }
        if changed { saveNow() }
    }

    /// Saves within a second. A save that is planned already is not pushed back, so a
    /// long answer is also saved while it is still being written.
    private func scheduleSave() {
        guard saveTask == nil else { return }
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled, let self else { return }
            self.saveTask = nil
            self.saveNow()
        }
    }

    private func saveNow() {
        guard canSave else { return }
        let sessions = sessions
        let url = historyURL
        writer.async { [weak self] in
            var problem: String?
            do {
                let data = try JSONEncoder().encode(sessions)
                try data.write(to: url, options: [.atomic, .completeFileProtection])
                try? FileManager.default.setAttributes(
                    [.posixPermissions: 0o600],
                    ofItemAtPath: url.path
                )
            } catch {
                problem = "Unable to save chat history: \(error.localizedDescription)"
            }
            let result = problem
            Task { @MainActor [weak self] in
                if self?.saveError != result { self?.saveError = result }
            }
        }
    }

    private func saveSelection() {
        if let id = selectedID {
            defaults.set(id.uuidString, forKey: selectionKey)
        } else {
            defaults.removeObject(forKey: selectionKey)
        }
    }

    private func removeMedia(for message: ChatMessage) {
        guard let filename = message.imageFilename else { return }
        images.removeObject(forKey: filename as NSString)
        try? FileManager.default.removeItem(at: mediaDirectory.appendingPathComponent(filename))
    }
}
