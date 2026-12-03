// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "DueCore",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "DueCore", targets: ["DueCore"]),
        .executable(name: "due-parse", targets: ["due-parse"]),
        .executable(name: "due-eval", targets: ["due-eval"]),
    ],
    targets: [
        .target(name: "DueCore"),
        .executableTarget(name: "due-parse", dependencies: ["DueCore"]),
        .executableTarget(name: "due-eval", dependencies: ["DueCore"]),
        .testTarget(name: "DueCoreTests", dependencies: ["DueCore"]),
    ]
)
