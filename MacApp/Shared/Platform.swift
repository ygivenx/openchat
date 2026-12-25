import SwiftUI

#if os(macOS)
import AppKit
typealias PlatformColor = NSColor
typealias PlatformImage = NSImage
#else
import UIKit
typealias PlatformColor = UIColor
typealias PlatformImage = UIImage
#endif

extension Image {
    init?(data: Data) {
        guard let image = PlatformImage(data: data) else { return nil }
        #if os(macOS)
        self.init(nsImage: image)
        #else
        self.init(uiImage: image)
        #endif
    }
}

enum Clipboard {
    static func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}

// ── Design ──
enum Theme {
    static let accent = dynamic(
        light: PlatformColor(red: 0.04, green: 0.35, blue: 0.52, alpha: 1),
        dark: PlatformColor(red: 0.35, green: 0.72, blue: 0.88, alpha: 1)
    )
    static let accentSoft = accent.opacity(0.12)
    static let surface = Color.primary.opacity(0.06)

    #if os(macOS)
    static let background = Color(nsColor: .textBackgroundColor)
    static let composer = Color(nsColor: .controlBackgroundColor)
    static let border = Color(nsColor: .separatorColor)

    private static func dynamic(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) {
            $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        })
    }
    #else
    static let background = Color(uiColor: .systemBackground)
    static let composer = Color(uiColor: .secondarySystemBackground)
    static let border = Color(uiColor: .separator)

    private static func dynamic(light: UIColor, dark: UIColor) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? dark : light })
    }
    #endif

    static let readingWidth: CGFloat = 760
}

struct LogoView: View {
    let size: CGFloat

    private static let image: Image? = Bundle.main.url(forResource: "Logo", withExtension: "png")
        .flatMap { try? Data(contentsOf: $0) }
        .flatMap(Image.init(data:))

    var body: some View {
        Group {
            if let image = Self.image {
                // The file is black, so it takes the text color to be seen in dark mode.
                image.renderingMode(.template).resizable().scaledToFit()
                    .foregroundStyle(.primary)
            } else {
                Theme.accent
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// A button that copies text and says so for a moment.
struct CopyButton: View {
    let title: String
    let text: String
    @State private var copied = false

    var body: some View {
        Button {
            Clipboard.copy(text)
            copied = true
            Task {
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                copied = false
            }
        } label: {
            Label(copied ? "Copied" : title, systemImage: copied ? "checkmark" : "doc.on.doc")
        }
    }
}
