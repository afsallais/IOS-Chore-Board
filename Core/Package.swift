// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ChoreCore",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [.library(name: "ChoreCore", targets: ["ChoreCore"])],
    targets: [
        .target(name: "ChoreCore"),
        .testTarget(name: "ChoreCoreTests", dependencies: ["ChoreCore"], resources: [.copy("Fixtures")]),
    ]
)
