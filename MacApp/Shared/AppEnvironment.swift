import SwiftUI

/// Gives views the parts of the app they observe.
struct AppEnvironment: ViewModifier {
    @ObservedObject var model: AppModel

    func body(content: Content) -> some View {
        content
            .environmentObject(model)
            .environmentObject(model.settings)
            .environmentObject(model.history)
            .environmentObject(model.requests)
            .tint(Theme.accent)
    }
}

/// What both apps do around their main view.
struct AppLifecycle: ViewModifier {
    @EnvironmentObject private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $model.showsSettings) {
                SettingsSheet().modifier(AppEnvironment(model: model))
            }
            .alert(
                "OpenChat",
                isPresented: Binding(
                    get: { model.errorMessage != nil },
                    set: { if !$0 { model.errorMessage = nil } }
                ),
                presenting: model.errorMessage
            ) { _ in
                Button("OK") {}
            } message: { Text($0) }
            .onAppear {
                // Chats can use any of the servers, so all lists are loaded.
                for connection in model.settings.connections
                where model.settings.modelLists[connection.id] == nil {
                    model.settings.fetchModels(for: connection.id)
                }
            }
            .onChange(of: scenePhase) { phase in
                if phase != .active { model.history.flush() }
            }
    }
}
