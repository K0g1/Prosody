// swift-tools-version: 6.0

import PackageDescription
import Foundation

let nativeLibraries = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent(".build/tinyasr").path

let package = Package(
    name: "Prosody",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(name: "ProsodyCore", targets: ["ProsodyCore"]),
        .executable(name: "ProsodyCLI", targets: ["ProsodyCLI"]),
        .executable(name: "Prosody", targets: ["ProsodyApp"]),
        .executable(name: "ProsodyValidation", targets: ["ProsodyValidation"])
    ],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.15.5"),
        .package(url: "https://github.com/sparkle-project/Sparkle.git", exact: "2.10.1")
    ],
    targets: [
        .target(name: "CTinyASR", linkerSettings: [.linkedLibrary("z")]),
        .target(name: "ProsodyIPC"),
        .executableTarget(name: "ProsodyCLI", dependencies: ["ProsodyIPC"]),
        .target(
            name: "ProsodyCore",
            dependencies: [
                "CTinyASR", "ProsodyIPC",
                .product(name: "FluidAudio", package: "FluidAudio"),
                .product(name: "Sparkle", package: "Sparkle")
            ],
            path: "Sources/ProsodyCore",
            resources: [.copy("Resources/ProsodyMenuBar.svg"), .copy("Resources/SpeechModelPackages.json"), .copy("Resources/TinyASR.json")],
            linkerSettings: [.unsafeFlags(["-L", nativeLibraries]), .linkedLibrary("tinyasr")]
        ),
        .executableTarget(
            name: "ProsodyApp",
            dependencies: ["ProsodyCore"],
            path: "Sources/ProsodyApp"
        ),
        .executableTarget(
            name: "ProsodyValidation",
            dependencies: [
                "ProsodyCore",
                .product(name: "FluidAudio", package: "FluidAudio")
            ],
            path: "Tools/ProsodyValidation"
        ),
        .testTarget(
            name: "ProsodyCoreTests",
            dependencies: ["ProsodyCore"],
            path: "Tests/ProsodyCoreTests"
        )
    ]
)
