// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Terjemah",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/argmaxinc/WhisperKit", from: "0.9.0"),
    ],
    targets: [
        .executableTarget(
            name: "Terjemah",
            dependencies: [.product(name: "WhisperKit", package: "WhisperKit")],
            path: "Sources/Terjemah"
        ),
    ]
)
