// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "EngineRoom",
    platforms: [.macOS(.v14)],
    targets: [
        // The sampling engine: plain C and Objective-C, no allocation on the hot path.
        .target(
            name: "EngineC",
            path: "Sources/EngineC",
            cSettings: [.unsafeFlags(["-O2", "-fno-objc-arc"])],
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("CoreFoundation"),
                .linkedFramework("Foundation"),
                .linkedFramework("SystemConfiguration"),
            ]
        ),
        // The app itself.
        .executableTarget(
            name: "EngineRoom",
            dependencies: ["EngineC"],
            path: "Sources/EngineRoom",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("Security"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("UserNotifications"),
                .linkedLibrary("sqlite3"),
            ]
        ),
        // Prints every engine reading next to the matching system tool.
        .executableTarget(
            name: "engine-check",
            dependencies: ["EngineC"],
            path: "Sources/engine-check",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
