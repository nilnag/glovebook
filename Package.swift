// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Glovebook",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "GlovebookCore", targets: ["GlovebookCore"]),
    ],
    targets: [
        .target(
            name: "GlovebookCore",
            path: "Sources/GlovebookCore"
        ),
        .testTarget(
            name: "GlovebookCoreTests",
            dependencies: ["GlovebookCore"],
            path: "Tests/GlovebookCoreTests"
        ),
    ]
)
