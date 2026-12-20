// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SkiMapCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "SkiMapCore", targets: ["SkiMapCore"]),
    ],
    targets: [
        .target(name: "SkiMapCore"),
        .testTarget(
            name: "SkiMapCoreTests",
            dependencies: ["SkiMapCore"],
            resources: [.copy("Golden")]
        ),
    ]
)
