// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "EspalierCore",
    platforms: [.macOS("27.0")],
    products: [.library(name: "EspalierCore", targets: ["EspalierCore"])],
    dependencies: [
        .package(url: "https://github.com/weichsel/ZIPFoundation.git", exact: "0.9.21")
    ],
    targets: [
        .target(name: "EspalierCore", dependencies: ["ZIPFoundation"]),
        .testTarget(name: "EspalierCoreTests", dependencies: ["EspalierCore", "ZIPFoundation"]),
    ]
)
