// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AsterCore",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "AsterCore", targets: ["AsterCore"]),
    ],
    targets: [
        .target(name: "AsterCore"),
        .testTarget(
            name: "AsterCoreTests",
            dependencies: ["AsterCore"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
