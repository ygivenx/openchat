import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 220, ideal: 248, max: 320)
                .safeAreaInset(edge: .top, spacing: 0) {
                    Button { model.newChat() } label: {
                        Label("New Chat", systemImage: "square.and.pencil")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 8)
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    Button { model.showsSettings = true } label: {
                        Label("Settings", systemImage: "gearshape")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                }
        } detail: {
            ChatView()
                .navigationTitle("OpenChat")
                .toolbar {
                    ToolbarItem(placement: .navigation) { ModelMenu() }
                    ToolbarItem(placement: .primaryAction) {
                        StylePicker().pickerStyle(.segmented).labelsHidden()
                    }
                }
        }
        .modifier(AppLifecycle())
        .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)
        ) { _ in
            model.requests.cancelAll()
            model.history.flush()
        }
    }
}
