// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Tuk",
    platforms: [.macOS(.v15)],
    dependencies: [.package(url: "https://github.com/midagedev/yeoul", exact: "0.3.0")],
    targets: [
        .target(name: "TukCore"),
        .executableTarget(name: "Tuk", dependencies: ["TukCore", .product(name: "Yeoul", package: "yeoul")]),
        .testTarget(name: "TukCoreTests", dependencies: ["TukCore"]),
    ],
    swiftLanguageModes: [.v5]
)
