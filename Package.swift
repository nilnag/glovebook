// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Glovebook",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "GlovebookCore", targets: ["GlovebookCore"]),
        .library(name: "GlovebookServices", targets: ["GlovebookServices"]),
    ],
    targets: [
        .target(
            name: "GlovebookCore",
            path: "Sources/GlovebookCore"
        ),
        .target(
            name: "GlovebookServices",
            dependencies: ["GlovebookCore"],
            path: "Sources/GlovebookServices"
        ),
        .testTarget(
            name: "GlovebookCoreTests",
            dependencies: ["GlovebookCore"],
            path: "Tests/GlovebookCoreTests"
        ),
        .testTarget(
            name: "GlovebookServicesTests",
            dependencies: ["GlovebookServices", "GlovebookCore"],
            path: "Tests/GlovebookServicesTests"
        ),
    ]
)
