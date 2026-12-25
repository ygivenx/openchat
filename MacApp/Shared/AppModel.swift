import SwiftUI

/// A file the model wants to save, shown in a dialog on iOS.
struct PendingExport: Identifiable {
    let id = UUID()
    let url: URL
    let finish: (Bool) -> Void
}

/// Holds the parts of the app together and carries out what the views ask for.
@MainActor
final class AppModel: ObservableObject {
    let settings: AppSettings
    let history: ChatStore
    let requests: ChatRequestController
    let engine: ChatEngine

    @Published var errorMessage: String?
    @Published var showsSettings = false
    @Published var pendingExport: PendingExport?
    /// The message of the user that is being changed.
    @Published var editing: ChatMessage?

    init(
        settings: AppSettings? = nil,
        history: ChatStore? = nil,
        requests: ChatRequestController? = nil
    ) {
        let history = history ?? ChatStore()
        let requests = requests ?? ChatRequestController()
        self.settings = settings ?? AppSettings()
        self.history = history
        self.requests = requests
        engine = ChatEngine(store: history, requests: requests)
        engine.saveFile = { [weak self] filename, content in
            await self?.save(content, as: filename) ?? false
        }
    }

    var selectedIsActive: Bool { requests.isActive(history.selectedID) }

    /// New chats follow the active server until their first message.
    func newChat() {
        editing = nil
        history.newChat()
    }

    func delete(_ id: UUID) {
        requests.cancel(sessionID: id)
        history.delete(id)
    }

    /// Returns whether the message was taken, so the composer can be cleared.
    func send(text: String, image: PreparedImage?, files: [AttachedFile]) -> Bool {
        if history.selected == nil { newChat() }
        guard let id = history.selectedID, let options = prepareRequest(id) else { return false }
        do {
            try engine.send(text: text, image: image, files: files, in: id, options: options)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func regenerate(_ messageID: UUID) {
        guard let id = history.selectedID, let options = prepareRequest(id) else { return }
        engine.regenerate(messageID, in: id, options: options)
    }

    func finishEditing(_ message: ChatMessage, text: String) {
        guard let id = history.selectedID, let options = prepareRequest(id) else { return }
        editing = nil
        engine.edit(message.id, text: text, in: id, options: options)
    }

    func stop() {
        if let id = history.selectedID { engine.stop(id) }
    }

    func selectModel(_ model: String, on connectionID: UUID) {
        settings.update(connectionID) { $0.model = model }
        settings.select(connectionID)
        if let id = history.selectedID {
            history.setModel(model, connectionID: connectionID, for: id)
        }
    }

    /// Ties the chat to its server and model, and checks that there is a model.
    private func prepareRequest(_ id: UUID) -> RequestOptions? {
        let session = history.session(id)
        let connection = settings.connection(for: session)
        let model = settings.model(for: session)
        guard !model.isEmpty else {
            errorMessage = "Choose a model for \(connection.name) in Settings first."
            return nil
        }
        history.setModel(model, connectionID: connection.id, for: id)
        return settings.requestOptions(for: history.session(id))
    }

    func export(_ id: UUID) {
        guard let chat = history.session(id) else { return }
        Task { _ = await save(chat.markdown, as: SafetyGuard.filename(chat.title + ".md")) }
    }

    /// Lets the user pick a place for a file. Returns whether it was saved.
    private func save(_ content: String, as filename: String) async -> Bool {
        #if os(macOS)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = filename
        panel.canCreateDirectories = true
        guard await panel.begin() == .OK, let url = panel.url else { return false }
        do {
            try Data(content.utf8).write(to: url, options: .atomic)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
        #else
        // Only one dialog can be open.
        guard pendingExport == nil else { return false }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let url = folder.appendingPathComponent(filename)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(content.utf8).write(to: url, options: .atomic)
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
        defer { try? FileManager.default.removeItem(at: folder) }
        return await withCheckedContinuation { continuation in
            var isFinished = false
            pendingExport = PendingExport(url: url) { [weak self] saved in
                // The dialog reports its result and later that it was closed.
                guard !isFinished else { return }
                isFinished = true
                self?.pendingExport = nil
                continuation.resume(returning: saved)
            }
        }
        #endif
    }
}
