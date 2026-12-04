// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "DwgKit",
    platforms: [.macOS(.v13), .iOS(.v16)],
    products: [
        .library(name: "DwgKit", targets: ["DwgKit"]),
    ],
    targets: [
        .target(name: "DwgKit"),
        .testTarget(name: "DwgKitTests", dependencies: ["DwgKit"], resources: [.copy("Fixtures")]),
    ]
)
