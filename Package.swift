// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Stoker",
    defaultLocalization: "de",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Stoker", targets: ["Stoker"])],
    targets: [
        .executableTarget(name: "Stoker"),
        .testTarget(name: "StokerTests", dependencies: ["Stoker"])
    ]
)
