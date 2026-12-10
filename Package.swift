// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Voltline",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Voltline", targets: ["Voltline"])
    ],
    targets: [
        // Pure game simulation: bikes, trails, arenas, AI, race logic, save models.
        // No Metal / AppKit imports so it can be unit-tested headless.
        .target(
            name: "VoltlineCore",
            path: "Sources/VoltlineCore"
        ),
        // The macOS app: SwiftUI shell, Metal renderer, audio synth, input.
        .executableTarget(
            name: "Voltline",
            dependencies: ["VoltlineCore"],
            path: "Sources/Voltline"
        ),
        .testTarget(
            name: "VoltlineCoreTests",
            dependencies: ["VoltlineCore"],
            path: "Tests/VoltlineCoreTests"
        )
    ],
    swiftLanguageVersions: [.v5]
)
