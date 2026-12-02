// swift-tools-version: 6.2
import PackageDescription
import Foundation

// The editor's bench (Sources/editor-bench/main.swift is its manual). PaintCore comes from the
// checkout at PAINTCORE_ROOT (default: this repository), so the same bench builds against an
// older commit to compare with.
let root = ProcessInfo.processInfo.environment["PAINTCORE_ROOT"] ?? "../.."
let package = Package(
    name: "editor-bench",
    platforms: [.macOS("15.0")],
    dependencies: [.package(name: "PaintCore", path: root)],
    targets: [
        .executableTarget(
            name: "editor-bench",
            dependencies: [.product(name: "PaintCore", package: "PaintCore")],
            swiftSettings: [.unsafeFlags(["-Ounchecked", "-wmo"], .when(configuration: .release))]
        ),
    ]
)
