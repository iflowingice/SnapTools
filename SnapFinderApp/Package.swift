// swift-tools-version: 5.8
import PackageDescription

let package = Package(
    name: "SnapFinderApp",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "SnapFinderApp", targets: ["SnapFinderApp"])
    ],
    targets: [
        .executableTarget(
            name: "SnapFinderApp",
            path: "Sources/SnapFinderApp"
        )
    ]
)
