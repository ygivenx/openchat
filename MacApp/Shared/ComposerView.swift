import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct ComposerView: View {
    @Binding var input: String

    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var history: ChatStore
    @EnvironmentObject private var requests: ChatRequestController
    @State private var image: PreparedImage?
    @State private var imageName = ""
    @State private var files: [AttachedFile] = []
    @State private var picksFile = false
    @State private var picksPhoto = false
    @State private var photo: PhotosPickerItem?
    @State private var isDropTarget = false
    @FocusState private var isFocused: Bool

    private var isActive: Bool { requests.isActive(history.selectedID) }

    private var text: String { input.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var canSend: Bool { !text.isEmpty || image != nil || !files.isEmpty }

    var body: some View {
        VStack(spacing: 8) {
            attachments
            field
            status
        }
        .frame(maxWidth: Theme.readingWidth)
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity)
        .onDrop(of: [.fileURL, .image], isTargeted: $isDropTarget, perform: drop)
        .fileImporter(
            isPresented: $picksFile,
            allowedContentTypes: [.item],
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls): urls.forEach(attach)
            case .failure(let error): model.errorMessage = error.localizedDescription
            }
        }
        .photosPicker(isPresented: $picksPhoto, selection: $photo, matching: .images)
        .onChange(of: photo) { item in
            guard let item else { return }
            photo = nil
            Task {
                do {
                    guard let data = try await item.loadTransferable(type: Data.self) else {
                        throw MediaError.invalidImage
                    }
                    attach(imageData: data, name: "Photo")
                } catch {
                    model.errorMessage = error.localizedDescription
                }
            }
        }
        .onAppear { focus() }
        .onChange(of: history.selectedID) { _ in focus() }
        .onChange(of: input) { text in
            // A suggestion was chosen.
            if text.hasSuffix(": "), !isFocused { isFocused = true }
        }
        #if os(macOS)
        .background(PasteMonitor(paste: paste))
        #endif
    }

    /// On a phone the keyboard would cover the chat, so it only opens on a tap.
    private func focus() {
        #if os(macOS)
        isFocused = true
        #endif
    }

    // MARK: - Parts

    @ViewBuilder
    private var attachments: some View {
        if image != nil || !files.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if let image, let preview = Image(data: image.data) {
                        chip(name: imageName) {
                            self.image = nil
                        } icon: {
                            preview.resizable().scaledToFill().frame(width: 28, height: 28)
                                .clipShape(RoundedRectangle(cornerRadius: 5))
                        }
                    }
                    ForEach(Array(files.enumerated()), id: \.offset) { index, file in
                        chip(name: file.name) {
                            files.remove(at: index)
                        } icon: {
                            Image(systemName: "doc.text")
                        }
                    }
                }
            }
        }
    }

    private func chip(
        name: String,
        remove: @escaping () -> Void,
        @ViewBuilder icon: () -> some View
    ) -> some View {
        HStack(spacing: 6) {
            icon()
            Text(name).lineLimit(1).truncationMode(.middle).frame(maxWidth: 180)
            Button(action: remove) { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove \(name)")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(6)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 8))
    }

    private var field: some View {
        HStack(alignment: .bottom, spacing: 4) {
            Menu {
                Button { picksPhoto = true } label: { Label("Add Photo…", systemImage: "photo") }
                Button { picksFile = true } label: { Label("Add Files…", systemImage: "doc") }
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 15))
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .foregroundStyle(.secondary)
            .fixedSize()
            .accessibilityLabel("Attach")

            TextField("Message OpenChat", text: $input, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 14.5))
                .lineLimit(1...8)
                .focused($isFocused)
                .onSubmit(send)
                .frame(minHeight: 30)

            if isActive {
                Button { model.stop() } label: { actionIcon("stop.circle.fill") }
                    .foregroundStyle(.red)
                    .buttonStyle(.plain)
                    .help("Stop response")
                    .accessibilityLabel("Stop response")
            } else {
                Button(action: send) { actionIcon("arrow.up.circle.fill") }
                    .foregroundStyle(canSend ? Theme.accent : Color.secondary.opacity(0.4))
                    .buttonStyle(.plain)
                    .disabled(!canSend)
                    .help("Send")
                    .accessibilityLabel("Send")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Theme.composer, in: RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14).strokeBorder(
                isFocused || isDropTarget ? Theme.accent.opacity(0.6) : Theme.border,
                lineWidth: isDropTarget ? 2 : 1
            )
        )
    }

    private func actionIcon(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: 24)).frame(width: 30, height: 30)
    }

    private var status: some View {
        HStack(spacing: 5) {
            if let problem = history.persistenceError {
                Image(systemName: "exclamationmark.triangle")
                Text(problem)
            } else {
                let connection = settings.connection(for: history.selected)
                Image(systemName: "lock.shield")
                Text(settings.apiKey(for: connection.id).isEmpty
                    ? "\(connection.name) · no API key"
                    : "\(connection.name) · API key secured in Keychain")
            }
            Spacer()
        }
        .font(.caption2)
        .foregroundStyle(history.persistenceError == nil ? Color.secondary : Color.orange)
    }

    // MARK: - Actions

    private func send() {
        guard canSend, !isActive else { return }
        if model.send(text: text, image: image, files: files) {
            input = ""
            image = nil
            files = []
        }
        focus()
    }

    private func attach(_ url: URL) {
        Task {
            do {
                // Large pictures take a moment to prepare.
                let attachment = try await Task.detached { try MediaProcessor.load(url) }.value
                switch attachment {
                case .image(let prepared, let name): set(prepared, name: name)
                case .file(let file): files.append(file)
                }
            } catch {
                model.errorMessage = error.localizedDescription
            }
        }
    }

    private func attach(imageData: Data, name: String) {
        Task {
            do {
                let prepared = try await Task.detached {
                    try MediaProcessor.prepareImage(imageData)
                }.value
                set(prepared, name: name)
            } catch {
                model.errorMessage = error.localizedDescription
            }
        }
    }

    private func set(_ prepared: PreparedImage, name: String) {
        image = prepared
        imageName = name
    }

    private func drop(_ providers: [NSItemProvider]) -> Bool {
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in attach(url) }
                }
            } else {
                _ = provider.loadDataRepresentation(
                    forTypeIdentifier: UTType.image.identifier
                ) { data, _ in
                    guard let data else { return }
                    Task { @MainActor in attach(imageData: data, name: "Dropped image") }
                }
            }
        }
        return !providers.isEmpty
    }

    #if os(macOS)
    /// Takes files and pictures from the clipboard. Text is left to the text field.
    private func paste() -> Bool {
        let pasteboard = NSPasteboard.general
        let urls = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] ?? []
        if !urls.isEmpty {
            urls.forEach(attach)
            return true
        }
        guard pasteboard.string(forType: .string) == nil,
              let data = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff) else {
            return false
        }
        attach(imageData: data, name: "Pasted image")
        return true
    }
    #endif
}

#if os(macOS)
/// Sees ⌘V before the text field does, because a text field ignores pictures.
private struct PasteMonitor: NSViewRepresentable {
    let paste: () -> Bool

    final class MonitorView: NSView {
        var paste: () -> Bool = { false }
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                // A sheet such as Settings has a window of its own.
                guard let self, modifiers.subtracting(.capsLock) == .command,
                      event.charactersIgnoringModifiers?.lowercased() == "v",
                      event.window === self.window, self.paste() else { return event }
                return nil
            }
        }
    }

    func makeNSView(context: Context) -> MonitorView { MonitorView() }

    func updateNSView(_ view: MonitorView, context: Context) { view.paste = paste }
}
#endif
