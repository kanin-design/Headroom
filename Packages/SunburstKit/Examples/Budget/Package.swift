// swift-tools-version: 6.2
import Foundation
import PackageDescription

// A month's budget as a sunburst: the same parts as a disk, on data that isn't one.

// SwiftPM names a package used by path after its folder, whatever that folder is called where it was cloned.
let sunburstKit = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().lastPathComponent

let package = Package(
    name: "Budget",
    platforms: [.macOS(.v14)],
    dependencies: [.package(path: "../..")],
    targets: [
        .executableTarget(name: "Budget", dependencies: [.product(name: "SunburstKit", package: sunburstKit)],
                          swiftSettings: [.swiftLanguageMode(.v6)]),
    ]
)
