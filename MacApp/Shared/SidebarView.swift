import SwiftUI

struct SidebarView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var history: ChatStore
    @EnvironmentObject private var requests: ChatRequestController
    @State private var search = ""
    @State private var deleteCandidate: ChatSession?
    @State private var renameCandidate: ChatSession?
    @State private var newTitle = ""

    var body: some View {
        let chats = search.isEmpty
            ? history.sessions
            : history.sessions.filter { $0.matches(search) }
        let pinned = chats.filter { $0.isPinned == true }
        let others = chats.filter { $0.isPinned != true }

        List(selection: $history.selectedID) {
            if !pinned.isEmpty {
                Section("Pinned") { ForEach(pinned, content: row) }
            }
            Section("Recents") { ForEach(others, content: row) }
        }
        .listStyle(.sidebar)
        .searchable(text: $search, placement: .sidebar, prompt: "Search chats")
        .overlay {
            if chats.isEmpty { Text("No chats found").foregroundStyle(.secondary) }
        }
        .confirmationDialog(
            "Delete this chat?",
            isPresented: isPresented($deleteCandidate),
            titleVisibility: .visible,
            presenting: deleteCandidate
        ) { chat in
            Button("Delete Chat", role: .destructive) { model.delete(chat.id) }
            Button("Cancel", role: .cancel) {}
        } message: { chat in
            Text("“\(chat.title)” and its attachments are removed from this device.")
        }
        .alert(
            "Rename chat",
            isPresented: isPresented($renameCandidate),
            presenting: renameCandidate
        ) { chat in
            TextField("Title", text: $newTitle)
            Button("Rename") { history.rename(chat.id, to: newTitle) }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func isPresented(_ item: Binding<ChatSession?>) -> Binding<Bool> {
        Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
    }

    private func row(_ chat: ChatSession) -> some View {
        HStack(spacing: 7) {
            Text(chat.title).lineLimit(1)
            Spacer(minLength: 4)
            if requests.isActive(chat.id) { ProgressView().controlSize(.mini) }
        }
        .tag(chat.id)
        .contextMenu {
            Button { history.togglePin(chat.id) } label: {
                chat.isPinned == true
                    ? Label("Unpin", systemImage: "pin.slash")
                    : Label("Pin", systemImage: "pin")
            }
            Button {
                newTitle = chat.title
                renameCandidate = chat
            } label: { Label("Rename…", systemImage: "pencil") }
            Button { model.export(chat.id) } label: {
                Label("Export as Markdown…", systemImage: "square.and.arrow.up")
            }
            .disabled(chat.messages.isEmpty)
            Divider()
            Button(role: .destructive) { deleteCandidate = chat } label: {
                Label("Delete…", systemImage: "trash")
            }
        }
        #if os(iOS)
        .swipeActions {
            Button { deleteCandidate = chat } label: { Label("Delete", systemImage: "trash") }
                .tint(.red)
        }
        #endif
    }
}
