import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import OpenChatCore

final class MediaTests: XCTestCase {
    /// A transparent PNG.
    private func png(width: Int, height: Int) throws -> Data {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(
            data, UTType.png.identifier as CFString, 1, nil
        ))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    func testImagesAreShrunkToJPEG() throws {
        let prepared = try MediaProcessor.prepareImage(png(width: 4096, height: 1024))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(prepared.data as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(CGImageSourceGetType(source) as String?, UTType.jpeg.identifier)
        XCTAssertEqual([image.width, image.height], [2048, 512])
        let small = try MediaProcessor.prepareImage(png(width: 10, height: 5))
        let smallSource = try XCTUnwrap(CGImageSourceCreateWithData(small.data as CFData, nil))
        XCTAssertEqual(CGImageSourceCreateImageAtIndex(smallSource, 0, nil)?.width, 10)
    }

    func testFilesAreSortedIntoImagesAndText() throws {
        let directory = try temporaryDirectory()
        func load(_ name: String, _ data: Data) throws -> Attachment {
            let url = directory.appendingPathComponent(name)
            try data.write(to: url)
            return try MediaProcessor.load(url)
        }
        guard case .image(_, "a.png") = try load("a.png", png(width: 2, height: 2)) else {
            return XCTFail("not an image")
        }
        guard case .file(let file) = try load("a.swift", Data("let a = 1".utf8)) else {
            return XCTFail("not a file")
        }
        XCTAssertEqual(file.content, "let a = 1")
        XCTAssertThrowsError(try load("a.bin", Data([0, 159, 146, 150])))
        XCTAssertThrowsError(try MediaProcessor.prepareImage(Data("no".utf8)))
    }

    func testLongFilesSayThatTheyWereCut() throws {
        let long = String(repeating: "ü", count: ChatEngine.maximumFileCharacters + 1)
        let file = try MediaProcessor.textFile(name: "a.txt", data: Data(long.utf8))
        XCTAssertTrue(file.content.hasSuffix("left out.]"))
    }
}
