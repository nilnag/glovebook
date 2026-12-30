// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Glovebook",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "GlovebookCore", targets: ["GlovebookCore"]),
        .library(name: "GlovebookServices", targets: ["GlovebookServices"]),
        .library(name: "GlovebookPersistence", targets: ["GlovebookPersistence"]),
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
        // The app compiles these files itself. This target lets the offline tests reach them too.
        .target(
            name: "GlovebookPersistence",
            dependencies: ["GlovebookCore", "GlovebookServices"],
            path: "Sources/GlovebookApp/Persistence"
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
        .testTarget(
            name: "GlovebookPersistenceTests",
            dependencies: ["GlovebookPersistence", "GlovebookServices", "GlovebookCore"],
            path: "Tests/GlovebookPersistenceTests"
        ),
    ]
)
