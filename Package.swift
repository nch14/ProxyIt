// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ProxyIt",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "ProxyIt", targets: ["ProxyIt"])],
    targets: [
        .target(name: "ProxyItCore"),
        .executableTarget(name: "ProxyIt", dependencies: ["ProxyItCore"], resources: [.copy("Assets")]),
        .testTarget(name: "ProxyItCoreTests", dependencies: ["ProxyItCore"])
    ]
)
