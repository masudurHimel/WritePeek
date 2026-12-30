// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "WritePeek",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "WritePeek",
            path: "Sources/WritePeek",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "WritePeekTests",
            dependencies: ["WritePeek"],
            path: "Tests/WritePeekTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
