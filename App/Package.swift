// swift-tools-version: 6.2
// Personal privacy build: use the existing compiler; tests establish compatibility.

import PackageDescription

let package = Package(
    name: "QuadMonitor",
    defaultLocalization: "en",
    platforms: [
        .macOS(.v13)
    ],
    targets: [
        .target(name: "CFrameEncoder", publicHeadersPath: "include"),
        .target(name: "VerifiedDisplayCore", dependencies: ["CFrameEncoder"]),
        .testTarget(name: "VerifiedDisplayCoreTests", dependencies: ["VerifiedDisplayCore"]),
        .target(name: "VerifiedUSB", dependencies: ["CLibUSB", "CFrameEncoder", "VerifiedDisplayCore"]),
        .testTarget(name: "VerifiedUSBTests", dependencies: ["VerifiedUSB", "VerifiedDisplayCore"]),
        .executableTarget(name: "VerifiedCapture", dependencies: ["VerifiedDisplayCore", "VerifiedUSB"]),
        .executableTarget(name: "VerifiedSession", dependencies: ["VerifiedDisplayCore", "VerifiedUSB"]),
        .testTarget(name: "VerifiedSessionTests", dependencies: ["VerifiedSession"]),
        .executableTarget(name: "VerifiedDesktopHost",
            cSettings: [.unsafeFlags(["-fobjc-arc"])],
            linkerSettings: [.linkedFramework("AppKit"), .linkedFramework("CoreGraphics")]),
        .systemLibrary(
            name: "CLibUSB",
            pkgConfig: "libusb-1.0",
            providers: [
                .brew(["libusb"])
            ]
        ),
        // Historical raw USB/IOSurface probes are retained only as upstream
        // reference source. They are deliberately not compiled into this app.
        .executableTarget(
            name: "QuadMonitor",
            dependencies: ["VerifiedDisplayCore", "VerifiedUSB"],
            exclude: [
                "App/DriverConfiguration.swift", "App/DriverOrchestrator.swift",
                "App/PermissionAdvisor.swift", "Display/DisplayManager.swift",
                "Power", "Protocol", "Transport", "Utilities", "Video"
            ],
            resources: [.process("Resources")],
            linkerSettings: [.linkedFramework("Foundation")]
        ),
        .testTarget(
            name: "QuadMonitorTests",
            dependencies: ["QuadMonitor"],
            // These four upstream tests exercise the excluded legacy CLI.
            exclude: ["QuadMonitorTests.swift"]
        ),
    ],
    swiftLanguageModes: [.v6]
)
