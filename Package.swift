// swift-tools-version: 5.10
import Foundation
import PackageDescription

let cltTestingPluginDir = "/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing"
let testTargetSwiftSettings: [SwiftSetting] = FileManager.default.fileExists(atPath: cltTestingPluginDir)
    ? [.unsafeFlags(["-plugin-path", cltTestingPluginDir])]
    : []

let package = Package(
    name: "Oribar",
    defaultLocalization: "en",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "OribarCore", targets: ["OribarCore"]),
        .library(name: "OribarSearch", targets: ["OribarSearch"]),
        .library(name: "OribarClipboard", targets: ["OribarClipboard"]),
        .library(name: "OribarExtensions", targets: ["OribarExtensions"]),
        .library(name: "OribarCapture", targets: ["OribarCapture"]),
        .library(name: "OribarUI", targets: ["OribarUI"]),
        .library(name: "OribarAppRuntime", targets: ["OribarAppRuntime"]),
        .executable(name: "OribarApp", targets: ["OribarApp"])
    ],
    targets: [
        .target(
            name: "OribarCore",
            dependencies: [],
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedFramework("Carbon"),
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("LocalAuthentication"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        .target(
            name: "OribarSearch",
            dependencies: ["OribarCore"]
        ),
        .target(
            name: "OribarClipboard",
            dependencies: ["OribarCore"]
        ),
        .target(
            name: "OribarExtensions",
            dependencies: ["OribarCore"]
        ),
        .target(
            name: "OribarCapture",
            dependencies: ["OribarCore"]
        ),
        .target(
            name: "OribarUI",
            dependencies: [
                "OribarCore",
                "OribarSearch",
                "OribarClipboard",
                "OribarExtensions",
                "OribarCapture"
            ]
        ),
        .target(
            name: "OribarAppRuntime",
            dependencies: [
                "OribarCore",
                "OribarSearch",
                "OribarClipboard",
                "OribarExtensions",
                "OribarCapture",
                "OribarUI"
            ]
        ),
        .executableTarget(
            name: "OribarApp",
            dependencies: [
                "OribarAppRuntime",
                "OribarCore",
                "OribarSearch",
                "OribarClipboard",
                "OribarExtensions",
                "OribarCapture",
                "OribarUI"
            ]
        ),
        .testTarget(
            name: "OribarCoreTests",
            dependencies: ["OribarCore"],
            swiftSettings: testTargetSwiftSettings
        ),
        .testTarget(
            name: "OribarSearchTests",
            dependencies: ["OribarSearch", "OribarCore"],
            swiftSettings: testTargetSwiftSettings
        ),
        .testTarget(
            name: "OribarClipboardTests",
            dependencies: ["OribarClipboard", "OribarCore"],
            swiftSettings: testTargetSwiftSettings
        ),
        .testTarget(
            name: "OribarExtensionsTests",
            dependencies: ["OribarExtensions", "OribarCore"],
            swiftSettings: testTargetSwiftSettings
        ),
        .testTarget(
            name: "OribarCaptureTests",
            dependencies: ["OribarCapture", "OribarCore"],
            swiftSettings: testTargetSwiftSettings
        ),
        .testTarget(
            name: "OribarAppTests",
            dependencies: [
                "OribarAppRuntime",
                "OribarUI",
                "OribarCapture",
                "OribarClipboard",
                "OribarExtensions",
                "OribarSearch",
                "OribarCore"
            ],
            swiftSettings: testTargetSwiftSettings
        )
    ],
    swiftLanguageVersions: [.v5]
)
