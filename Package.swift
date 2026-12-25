// swift-tools-version:5.9
import Foundation
import PackageDescription

// SwiftUI exists only on Apple platforms. On Linux, CI builds and tests the core alone.
let coreOnly = ProcessInfo.processInfo.environment["SHIPDECK_CORE_ONLY"] != nil

var targets: [Target] = [
    // Talks to GitHub and decides what things mean. No UI, so it is easy to test.
    .target(name: "ShipdeckCore"),
    .testTarget(name: "ShipdeckCoreTests", dependencies: ["ShipdeckCore"]),
]
var packages: [Package.Dependency] = []
if !coreOnly {
    // The only third-party code in the app: in-app updates.
    packages.append(.package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.9.6"))
    targets.append(.executableTarget(name: "Shipdeck", dependencies: ["ShipdeckCore", .product(name: "Sparkle", package: "Sparkle")]))
}

let package = Package(name: "Shipdeck", platforms: [.macOS(.v14)], dependencies: packages, targets: targets)
