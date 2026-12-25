import SwiftUI
import UIKit

struct ContentView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        NavigationSplitView {
            SidebarView()
                .navigationTitle("OpenChat")
                .toolbar {
                    ToolbarItem(placement: .navigationBarLeading) {
                        Button { model.showsSettings = true } label: {
                            Label("Settings", systemImage: "gearshape")
                        }
                    }
                    ToolbarItem(placement: .navigationBarTrailing) { newChatButton }
                }
        } detail: {
            ChatView()
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .principal) { ModelMenu() }
                    ToolbarItemGroup(placement: .navigationBarTrailing) {
                        Menu { StylePicker() } label: {
                            Label("Response style", systemImage: "slider.horizontal.3")
                        }
                        newChatButton
                    }
                }
        }
        .modifier(AppLifecycle())
        .sheet(item: $model.pendingExport) { export in
            ExportPicker(export: export).ignoresSafeArea()
        }
    }

    private var newChatButton: some View {
        Button { model.newChat() } label: {
            Label("New Chat", systemImage: "square.and.pencil")
        }
    }
}

/// Lets the user pick where a file goes, and reports also when they cancel.
private struct ExportPicker: UIViewControllerRepresentable {
    let export: PendingExport

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let finish: (Bool) -> Void

        init(finish: @escaping (Bool) -> Void) { self.finish = finish }

        func documentPicker(
            _ controller: UIDocumentPickerViewController,
            didPickDocumentsAt urls: [URL]
        ) {
            finish(true)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            finish(false)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(finish: export.finish) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: [export.url], asCopy: true)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIDocumentPickerViewController, context: Context) {}

    /// Swiping the sheet away does not always call the delegate.
    static func dismantleUIViewController(
        _ picker: UIDocumentPickerViewController,
        coordinator: Coordinator
    ) {
        coordinator.finish(false)
    }
}
