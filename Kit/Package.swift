// swift-tools-version:5.9
import PackageDescription

// Everything about talking to a shipkey issuer that needs no screen: links, wire formats, the client.
// It builds and tests on macOS with `swift test`, without a simulator.
let package = Package(
    name: "ShipkeyKit",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [.library(name: "ShipkeyKit", targets: ["ShipkeyKit"])],
    targets: [
        .target(name: "ShipkeyKit"),
        .testTarget(name: "ShipkeyKitTests", dependencies: ["ShipkeyKit"])
    ]
)
