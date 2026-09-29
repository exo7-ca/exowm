// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "exowm",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "exowm", targets: ["exowm"]),
    ],
    dependencies: [
        // MIT, like the toml++ library it wraps; both are GPL-2.0-compatible (see NOTICE).
        .package(url: "https://github.com/mattt/swift-toml.git", from: "2.0.0"),
    ],
    targets: [
        // Pure Swift: model, commands, layout, config parsing. Never imports AppKit or ApplicationServices
        // (DESIGN.md §6.1).
        .target(name: "ExoCore", dependencies: [.product(name: "TOML", package: "swift-toml")]),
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
