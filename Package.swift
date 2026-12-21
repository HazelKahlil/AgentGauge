// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Nous",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "NousCore", targets: ["NousCore"]),
        .executable(name: "NousApp", targets: ["NousApp"]),
        .executable(name: "NousCleanup", targets: ["NousCleanup"]),
        .executable(name: "NousProbe", targets: ["NousProbe"])
    ],
    targets: [
        .target(
            name: "CNativeDockTile",
            path: "Sources/CNativeDockTile",
            publicHeadersPath: "include"
        ),
        .target(
            name: "NousCore",
            dependencies: ["CNativeDockTile"],
            path: "Sources/NousCore",
            linkerSettings: [
                .linkedLibrary("sqlite3")
            ]
        ),
        .executableTarget(
            name: "NousApp",
            dependencies: ["NousCore"],
            path: "Sources/NousApp"
        ),
        .executableTarget(
            name: "NousCleanup",
            dependencies: ["CNativeDockTile"],
            path: "Sources/NousCleanup"
        ),
        .executableTarget(
            name: "NousProbe",
            dependencies: ["NousCore", "CNativeDockTile"],
            path: "Sources/NousProbe"
        ),
        .testTarget(
            name: "NousAppTests",
            dependencies: ["NousApp"]
        ),
        .testTarget(
            name: "NousCoreTests",
            dependencies: ["NousCore"],
            path: "Tests/NousCoreTests",
            resources: [.copy("Fixtures")]
        )
    ]
)
