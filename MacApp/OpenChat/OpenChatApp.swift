import SwiftUI

@main
struct OpenChatApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .modifier(AppEnvironment(model: model))
                .frame(minWidth: 760, minHeight: 520)
        }
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Chat") { model.newChat() }
                    .keyboardShortcut("n", modifiers: .command)
            }
            CommandGroup(replacing: .saveItem) {
                Button("Export Chat…") {
                    if let id = model.history.selectedID { model.export(id) }
                }
                .keyboardShortcut("e", modifiers: [.command, .shift])
            }
            CommandMenu("Chat") {
                Button("Stop Response") { model.stop() }
                    .keyboardShortcut(".", modifiers: .command)
            }
        }
        Settings {
            SettingsView()
                .modifier(AppEnvironment(model: model))
                .frame(width: 560, height: 620)
        }
    }
}
