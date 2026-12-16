// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "HomePulse",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "HomePulse", targets: ["HomePulse"])
    ],
    targets: [
        .executableTarget(
            name: "HomePulse",
            path: "Sources/MijiaBar"
        )
    ]
)
