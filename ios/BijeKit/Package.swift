// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BijeKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "BijeKit", targets: ["BijeKit"]),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.0.0"),
    ],
    targets: [
        .target(
            name: "BijeKit",
            dependencies: [.product(name: "GRDB", package: "GRDB.swift")],
            resources: [.copy("Resources/emoji.json")]
        ),
        .testTarget(
            name: "BijeKitTests",
            dependencies: ["BijeKit"]
        ),
    ],
    swiftLanguageModes: [.v5]
)
