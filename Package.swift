// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "ChoreBoard",
    platforms: [.iOS(.v17)],
    products: [.executable(name: "ChoreBoard", targets: ["ChoreBoard"])],
    dependencies: [.package(url: "https://github.com/firebase/firebase-ios-sdk", from: "11.0.0")],
    targets: [.executableTarget(name: "ChoreBoard", dependencies: [.product(name: "FirebaseAuth", package: "firebase-ios-sdk"), .product(name: "FirebaseFirestore", package: "firebase-ios-sdk")])]
)
