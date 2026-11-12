// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AsterCore",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "AsterCore", targets: ["AsterCore"]),
        .executable(name: "aster-scan", targets: ["aster-scan"]),
    ],
    dependencies: [
        // The only approved third-party dependency.
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.12.0"),
    ],
    targets: [
        .target(
            name: "AsterCore",
            dependencies: [.product(name: "GRDB", package: "GRDB.swift")],
            resources: [.copy("Resources/countries.json")]
        ),
        .executableTarget(
            name: "aster-scan",
            dependencies: ["AsterCore"]
        ),
        .testTarget(
            name: "AsterCoreTests",
            dependencies: ["AsterCore", .product(name: "GRDB", package: "GRDB.swift")],
            resources: [.copy("Fixtures")]
        ),
    ]
)
