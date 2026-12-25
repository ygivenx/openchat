import SwiftUI

/// Picks the server and model of the selected chat.
struct ModelMenu: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var history: ChatStore
    @EnvironmentObject private var requests: ChatRequestController

    var body: some View {
        let current = settings.model(for: history.selected)
        let currentConnection = settings.connection(for: history.selected)
        let isActive = requests.isActive(history.selectedID)

        Menu {
            ForEach(settings.connections) { connection in
                Section(connection.name) {
                    ForEach(models(of: connection), id: \.self) { name in
                        Button { model.selectModel(name, on: connection.id) } label: {
                            if name == current, connection.id == currentConnection.id {
                                Label(name, systemImage: "checkmark")
                            } else {
                                Text(name)
                            }
                        }
                    }
                }
            }
            Divider()
            Button("Reload Models") {
                settings.connections.forEach { settings.fetchModels(for: $0.id) }
            }
        } label: {
            HStack(spacing: 6) {
                Text(current.isEmpty ? "Choose a model" : current)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .font(.system(size: 13))
            .padding(.horizontal, 10)
            .frame(height: 26)
            .frame(maxWidth: 260)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 7))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .disabled(isActive)
        .help(isActive ? "Stop this response before changing models" : "Model for this chat")
        .accessibilityLabel("Model: \(current)")
    }

    /// The known models, or the one from the settings while there is no list.
    private func models(of connection: SavedConnection) -> [String] {
        let known = settings.models(for: connection.id)
        if !known.isEmpty || connection.model.isEmpty { return known }
        return [connection.model]
    }
}

struct StylePicker: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Picker("Response style", selection: $settings.style) {
            ForEach(ResponseStyle.allCases) { Text($0.label).tag($0) }
        }
        .help("Response length and depth")
    }
}
