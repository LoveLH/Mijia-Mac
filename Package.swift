// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "MijiaBar",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "MijiaBar", targets: ["MijiaBar"])
    ],
    targets: [
        .executableTarget(
            name: "MijiaBar",
            path: "Sources/MijiaBar"
        )
    ]
)
