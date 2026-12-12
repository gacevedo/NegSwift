// swift-tools-version: 6.0

import Foundation
import PackageDescription

/// Homebrew LibRaw on macOS (arm64 then Intel prefix). `NEGSWIFT_LIBRAW=0` forces the stub so
/// `swift test` still builds when headers are absent (S14 optional target).
///
/// Plain file checks only — no `brew` subprocess, so the result does not depend on PATH.
/// Xcode caches this manifest's result by file contents: if LibRaw was missing when Xcode
/// first evaluated it, use File ▸ Packages ▸ Reset Package Caches (the stub emits a warning).
func librawPrefix() -> String? {
    if ProcessInfo.processInfo.environment["NEGSWIFT_LIBRAW"] == "0" {
        return nil
    }
    for prefix in ["/opt/homebrew/opt/libraw", "/usr/local/opt/libraw"] {
        if FileManager.default.fileExists(atPath: "\(prefix)/include/libraw/libraw.h") {
            return prefix
        }
    }
    return nil
}

let librawHome = librawPrefix()
let librawCSettings: [CSetting] = {
    guard let prefix = librawHome else { return [] }
    return [
        .define("NEGSWIFT_HAS_LIBRAW", .when(platforms: [.macOS])),
        .unsafeFlags(["-I\(prefix)/include"], .when(platforms: [.macOS])),
    ]
}()
let librawLinkerSettings: [LinkerSetting] = {
    var settings: [LinkerSetting] = [
        .linkedFramework("Accelerate"),
    ]
    guard let prefix = librawHome else { return settings }
    settings.append(
        .unsafeFlags(
            ["-L\(prefix)/lib", "-lraw_r", "-Xlinker", "-rpath", "-Xlinker", "\(prefix)/lib"],
            .when(platforms: [.macOS])
        )
    )
    return settings
}()

let package = Package(
    name: "NegSwiftEngine",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .library(name: "NegSwiftEngine", targets: ["NegSwiftEngine"]),
        .executable(name: "negswift-engine-swift", targets: ["negswift-engine-swift"]),
    ],
    targets: [
        .target(
            name: "NegSwiftLibRaw",
            publicHeadersPath: "include",
            cSettings: librawCSettings,
            linkerSettings: librawLinkerSettings
        ),
        .target(
            name: "NegSwiftEngine",
            dependencies: ["NegSwiftLibRaw"],
            resources: [.process("Resources")],
            swiftSettings: [
                // Local package only — Xcode rejects unsafeFlags on remote deps.
                // Debug -Onone is ~9 min for a 45 MP export; -O is ~25 s.
                .unsafeFlags(["-O"], .when(configuration: .debug)),
            ]
        ),
        .executableTarget(
            name: "negswift-engine-swift",
            dependencies: ["NegSwiftEngine"]
        ),
        .testTarget(
            name: "NegSwiftEngineTests",
            dependencies: ["NegSwiftEngine"]
        ),
    ]
)
