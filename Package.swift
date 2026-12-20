// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ClaudePopup",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "ClaudePopup",
            path: "Sources/ClaudePopup",
            linkerSettings: [.linkedFramework("Carbon")]
        ),
        .testTarget(
            name: "ClaudePopupTests",
            dependencies: ["ClaudePopup"],
            path: "Tests/ClaudePopupTests"
        )
    ]
)
