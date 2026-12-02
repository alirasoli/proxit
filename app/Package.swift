// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Proxit",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Proxit",
            path: "Sources/Proxit"
        )
    ]
)
