// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ClipHarbor",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "ClipHarbor", targets: ["ClipHarbor"])],
    targets: [
        .executableTarget(name: "ClipHarbor"),
        .testTarget(name: "ClipHarborTests", dependencies: ["ClipHarbor"])
    ]
)
