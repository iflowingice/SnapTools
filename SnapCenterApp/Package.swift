// swift-tools-version: 5.8
import PackageDescription

let package = Package(
    name: "SnapCenterApp",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "SnapCenterApp", targets: ["SnapCenterApp"])
    ],
    targets: [
        .executableTarget(
            name: "SnapCenterApp",
            path: "Sources/SnapCenterApp"
        )
    ]
)
