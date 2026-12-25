import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct PreparedImage: Equatable {
    let data: Data
    let mimeType: String
}

enum MediaError: LocalizedError {
    case imageTooLarge, invalidImage, encodingFailed, fileTooLarge
    case unsupportedFile(String)

    var errorDescription: String? {
        switch self {
        case .imageTooLarge: return "Images must be smaller than 25 MB."
        case .invalidImage: return "The selected file is not a supported image."
        case .encodingFailed: return "The image could not be prepared for upload."
        case .fileTooLarge: return "Files must be smaller than 5 MB."
        case .unsupportedFile(let name): return "\(name) is not a text file or a supported image."
        }
    }
}

enum Attachment {
    case image(PreparedImage, name: String)
    case file(AttachedFile)
}

enum MediaProcessor {
    static let maximumImageBytes = 25 * 1024 * 1024
    static let maximumFileBytes = 5 * 1024 * 1024
    static let maximumImageDimension = 2_048

    /// Shrinks a picture, turns it upright and stores it as JPEG.
    static func prepareImage(_ data: Data) throws -> PreparedImage {
        guard data.count <= maximumImageBytes else { throw MediaError.imageTooLarge }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumImageDimension,
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(
                source, 0, options as CFDictionary
              ) else {
            throw MediaError.invalidImage
        }
        // JPEG has no transparency, so the picture is drawn on white.
        guard let context = CGContext(
            data: nil,
            width: image.width,
            height: image.height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { throw MediaError.encodingFailed }
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(bounds)
        context.draw(image, in: bounds)

        let output = NSMutableData()
        guard let flat = context.makeImage(),
              let destination = CGImageDestinationCreateWithData(
                output, UTType.jpeg.identifier as CFString, 1, nil
              ) else { throw MediaError.encodingFailed }
        let quality = [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary
        CGImageDestinationAddImage(destination, flat, quality)
        guard CGImageDestinationFinalize(destination) else { throw MediaError.encodingFailed }
        return PreparedImage(data: output as Data, mimeType: "image/jpeg")
    }

    /// Reads a file the user picked: as a picture if it is one, and as text otherwise.
    static func load(_ url: URL) throws -> Attachment {
        // Files from outside the sandbox need this on iOS and for dropped files.
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        let name = url.lastPathComponent
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .contentTypeKey])
        let size = values.fileSize ?? 0
        // SVG is a picture to the system, but models read it as text.
        if let type = values.contentType, type.conforms(to: .image), !type.conforms(to: .svg) {
            guard size <= maximumImageBytes else { throw MediaError.imageTooLarge }
            return .image(try prepareImage(Data(contentsOf: url)), name: name)
        }
        guard size <= maximumFileBytes else { throw MediaError.fileTooLarge }
        return .file(try textFile(name: name, data: Data(contentsOf: url)))
    }

    static func textFile(name: String, data: Data) throws -> AttachedFile {
        guard let text = String(data: data, encoding: .utf8), !text.contains("\0") else {
            throw MediaError.unsupportedFile(name)
        }
        let limit = ChatEngine.maximumFileCharacters
        let content = text.count > limit
            ? text.prefix(limit) + "\n[The file is longer. The rest was left out.]"
            : text
        return AttachedFile(name: name, content: content)
    }
}
