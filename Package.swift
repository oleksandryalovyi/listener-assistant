// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "ListenerHelper",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/argmaxinc/WhisperKit.git", from: "0.9.0"),
    ],
    targets: [
        .executableTarget(
            name: "ListenerHelper",
            dependencies: [.product(name: "WhisperKit", package: "WhisperKit")],
            path: "Sources/ListenerHelper"
        ),
    ]
)
