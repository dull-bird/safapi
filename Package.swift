// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SafaPi",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "SafariPiCore", targets: ["SafariPiCore"]),
        .executable(name: "SafaPi", targets: ["SafariPiApp"])
    ],
    targets: [
        .target(
            name: "SafariPiCore",
            path: "Sources/SafariPiCore"
        ),
        .executableTarget(
            name: "SafariPiApp",
            dependencies: ["SafariPiCore"],
            path: "Sources/SafariPiApp",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("Carbon"),
                .linkedFramework("OSAKit"),
                .linkedFramework("SafariServices"),
                .linkedFramework("Vision")
            ]
        ),
        .testTarget(name: "SafariPiAppTests", dependencies: ["SafariPiApp"], path: "Tests/SafariPiAppTests"),
        .testTarget(
            name: "SafariPiCoreTests",
            dependencies: ["SafariPiCore"],
            path: "Tests/SafariPiCoreTests"
        )
    ]
)
