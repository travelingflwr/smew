// swift-tools-version: 6.0
import PackageDescription

// SmewCore fetches and decides and never draws, so it can answer another device
// later. SmewViews draws, and has nothing in it that only a Mac has. SmewServer
// runs in the menu bar and does the work; SmewMac is a window on it, with the trackpad
// and the keyboard.
let package = Package(
    name: "Smew",
    platforms: [.macOS(.v15), .iOS(.v18), .watchOS(.v11)],
    products: [
        .library(name: "SmewCore", targets: ["SmewCore"]),
        .library(name: "SmewViews", targets: ["SmewViews"]),
    ],
    targets: [
        .target(name: "SmewCore"),
        .target(name: "SmewViews", dependencies: ["SmewCore"]),
        .executableTarget(name: "SmewServer", dependencies: ["SmewCore"]),
        .executableTarget(name: "SmewMac", dependencies: ["SmewCore", "SmewViews"]),
        .testTarget(name: "SmewCoreTests", dependencies: ["SmewCore"]),
    ]
)
