// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Terjemah",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Terjemah",
            path: "Sources/Terjemah"
        ),
    ]
)
