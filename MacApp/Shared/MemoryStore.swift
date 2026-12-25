import Foundation

/// Facts the model saved for later chats.
final class MemoryStore {
    static let shared = MemoryStore(directory: ChatStore.defaultDirectory)

    private let url: URL
    private let lock = NSLock()

    init(directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        url = directory.appendingPathComponent("memory.json")
    }

    var items: [String] {
        lock.lock()
        defer { lock.unlock() }
        return load()
    }

    func remember(_ text: String) -> Bool {
        change { items in
            items.removeAll { $0 == text }
            items.append(text)
            if items.count > 100 { items.removeFirst(items.count - 100) }
        }
    }

    @discardableResult
    func forget(_ text: String) -> Bool {
        change { $0.removeAll { $0 == text } }
    }

    func recall() -> String {
        let items = items
        guard !items.isEmpty else { return "No saved memory." }
        return items.enumerated().map { "\($0 + 1). \($1)" }.joined(separator: "\n")
    }

    private func change(_ edit: (inout [String]) -> Void) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        var items = load()
        edit(&items)
        guard let data = try? JSONEncoder().encode(items) else { return false }
        return (try? data.write(to: url, options: [.atomic, .completeFileProtection])) != nil
    }

    private func load() -> [String] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([String].self, from: data)) ?? []
    }
}
