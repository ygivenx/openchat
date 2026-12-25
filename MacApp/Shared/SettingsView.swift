import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @State private var memories: [String] = []

    var body: some View {
        Form {
            connections
            server
            modelSection
            assistant
            memorySection
            Section {
                Label(
                    "Chats and attachments stay on this device. API keys are in the Keychain and"
                        + " are sent only to their own server.",
                    systemImage: "lock.shield"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { memories = MemoryStore.shared.items }
    }

    private var id: UUID { settings.activeConnectionID }

    // MARK: - Sections

    private var connections: some View {
        Section("Connections") {
            ForEach(settings.connections) { connection in
                HStack {
                    Button { settings.select(connection.id) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: connection.id == id
                                ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(connection.id == id ? Theme.accent : .secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(connection.name)
                                Text(connection.baseURL)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Menu {
                        Button("Duplicate") { settings.duplicate(connection.id) }
                        Button("Delete", role: .destructive) { settings.delete(connection.id) }
                            .disabled(settings.connections.count < 2)
                    } label: {
                        Image(systemName: "ellipsis.circle").foregroundStyle(.secondary)
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .accessibilityLabel("Actions for \(connection.name)")
                }
            }
            Button { settings.addConnection() } label: {
                Label("Add Connection", systemImage: "plus")
            }
        }
    }

    private var server: some View {
        Section {
            TextField("Name", text: field(\.name))
            TextField("Base URL", text: field(\.baseURL))
                .modifier(PlainInput(isURL: true))
            SecureField("API Key (optional for local servers)", text: Binding(
                get: { settings.apiKey(for: id) },
                set: { settings.setAPIKey($0, for: id) }
            ))
            if isUnprotected {
                Label(
                    "This address uses http, so the API key is sent without encryption.",
                    systemImage: "exclamationmark.triangle"
                )
                .font(.caption)
                .foregroundStyle(.orange)
            }
        } header: {
            Text("Server")
        }
    }

    private var modelSection: some View {
        Section("Model") {
            TextField("Model ID", text: field(\.model)).modifier(PlainInput(isURL: false))
            let models = settings.models(for: id)
            if !models.isEmpty {
                Picker("Available models", selection: field(\.model)) {
                    if !models.contains(settings.active.model) {
                        Text(settings.active.model).tag(settings.active.model)
                    }
                    ForEach(models, id: \.self) { Text($0).tag($0) }
                }
            }
            HStack {
                Button { settings.fetchModels(for: id) } label: {
                    Label("Test Connection", systemImage: "antenna.radiowaves.left.and.right")
                }
                .disabled(settings.active.baseURL.isEmpty)
                Spacer()
                testResult
            }
        }
    }

    @ViewBuilder
    private var testResult: some View {
        switch settings.modelLists[id] {
        case .loading: ProgressView().controlSize(.small)
        case .loaded(let models):
            Text("OK, \(models.count) model(s)").font(.caption).foregroundStyle(.green)
        case .failed(let message):
            Text(message).font(.caption).foregroundStyle(.red).textSelection(.enabled)
        case nil: EmptyView()
        }
    }

    private var assistant: some View {
        Section {
            TextField(
                "Instructions",
                text: $settings.instructions,
                prompt: Text("For example: Answer in German and keep code short."),
                axis: .vertical
            )
            .lineLimit(2...8)
            StylePicker()
            Toggle("Allow tools", isOn: $settings.usesTools)
        } header: {
            Text("Assistant")
        } footer: {
            Text("Instructions go along with every message. Tools let the model search the web,"
                + " read web pages, remember facts and save files where you choose.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var memorySection: some View {
        Section("Memory") {
            if memories.isEmpty {
                Text("The model has not saved anything.").foregroundStyle(.secondary)
            }
            ForEach(memories, id: \.self) { memory in
                HStack {
                    Text(memory).textSelection(.enabled)
                    Spacer()
                    Button {
                        MemoryStore.shared.forget(memory)
                        memories = MemoryStore.shared.items
                    } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Forget \(memory)")
                }
            }
        }
    }

    // MARK: - Helpers

    private func field(_ path: WritableKeyPath<SavedConnection, String>) -> Binding<String> {
        let id = id
        return Binding(
            get: { settings.connection(id)?[keyPath: path] ?? "" },
            set: { value in settings.update(id) { $0[keyPath: path] = value } }
        )
    }

    /// Whether a key goes to another machine without encryption.
    private var isUnprotected: Bool {
        guard let url = URL(string: settings.active.baseURL.trimmingCharacters(in: .whitespaces)),
              url.scheme?.lowercased() == "http", !settings.apiKey(for: id).isEmpty else {
            return false
        }
        return !["localhost", "127.0.0.1", "::1", "[::1]"].contains(url.host ?? "")
    }
}

/// Settings in a sheet, with a button to close it.
struct SettingsSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SettingsView()
                .navigationTitle("Settings")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
        #if os(macOS)
        .frame(width: 560, height: 620)
        #endif
    }
}

private struct PlainInput: ViewModifier {
    let isURL: Bool

    func body(content: Content) -> some View {
        #if os(iOS)
        content
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .keyboardType(isURL ? .URL : .default)
        #else
        content.autocorrectionDisabled()
        #endif
    }
}
