// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AppDrop",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "AppDrop", targets: ["AppDrop"])],
    targets: [
        .executableTarget(name: "AppDrop"),
        .testTarget(name: "AppDropTests", dependencies: ["AppDrop"])
    ]
)
