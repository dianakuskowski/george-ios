// swift-tools-version: 6.0
import PackageDescription

// GeorgeCore holds everything that does not need UIKit, SwiftUI, Core Data or CloudKit:
// validation, period maths, CSV, duplicate detection and report text.
// It is Foundation-only on purpose so its tests run anywhere, fast.
let package = Package(
    name: "GeorgeCore",
    platforms: [.iOS(.v18), .macOS(.v14)],
    products: [
        .library(name: "GeorgeCore", targets: ["GeorgeCore"])
    ],
    targets: [
        .target(name: "GeorgeCore", swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "GeorgeCoreTests", dependencies: ["GeorgeCore"], swiftSettings: [.swiftLanguageMode(.v5)])
    ]
)
