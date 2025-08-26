// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "OKXWatcherApp",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "OKXWatcherApp", targets: ["OKXWatcherApp"])
    ],
    dependencies: [],
    targets: [
        .executableTarget(
            name: "OKXWatcherApp",
            dependencies: [],
            path: "Sources/OKXWatcherApp"),
        .testTarget(
            name: "OKXWatcherAppTests",
            dependencies: ["OKXWatcherApp"],
            path: "Tests/OKXWatcherAppTests"),
    ]
)
