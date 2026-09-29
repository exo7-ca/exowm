// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "exowm",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "exowm", targets: ["exowm"]),
    ],
    targets: [
        // Pure Swift: model, commands, layout. Never imports AppKit or ApplicationServices (DESIGN.md §6.1).
        .target(name: "ExoCore"),
        // macOS glue: Accessibility, SkyLight, displays, hotkeys, overlays, config I/O.
        .target(
            name: "ExoMac",
            dependencies: ["ExoCore"],
            linkerSettings: [
                // SkyLight is private; PrivateAPIs.swift uses it to focus a single window (same flags as OmniWM).
                .unsafeFlags(["-F/System/Library/PrivateFrameworks", "-framework", "SkyLight"]),
            ]
        ),
        // The app: menu-bar agent and controller.
        .executableTarget(name: "exowm", dependencies: ["ExoCore", "ExoMac"]),
        .testTarget(name: "ExoCoreTests", dependencies: ["ExoCore"]),
    ]
)
