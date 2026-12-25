// swift-tools-version: 5.9
import PackageDescription

// Runs the tests of the code that both apps share: `swift test` in this folder.
let package = Package(
    name: "OpenChatCore",
    platforms: [.macOS(.v13), .iOS(.v16)],
    targets: [
        .target(
            name: "OpenChatCore",
            path: "Shared",
            exclude: ["PrivacyInfo.xcprivacy"]
        ),
        .testTarget(
            name: "OpenChatCoreTests",
            dependencies: ["OpenChatCore"],
            path: "OpenChatTests"
        )
    ]
)
