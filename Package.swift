// swift-tools-version: 6.0

import Foundation
import PackageDescription

// Rust core (rust/). The Build IPA workflow compiles it for iPhone and writes its
// Swift bindings to Sources/AppCore and Sources/AppCoreFFI before building. With
// no rust/ folder (or before those files exist) the app builds without it.
let packageDir = Context.packageDirectory
let rustLibDir = packageDir + "/rust/target/aarch64-apple-ios/release"
let hasRust = FileManager.default.fileExists(atPath: packageDir + "/rust/Cargo.toml")
    && FileManager.default.fileExists(atPath: packageDir + "/Sources/AppCore/AppCore.swift")

let rustTargets: [Target] = hasRust ? [
    .target(
        name: "AppCoreFFI",
        path: "Sources/AppCoreFFI",
        linkerSettings: [
            .unsafeFlags(["-L", rustLibDir]),
            .linkedLibrary("app_core"),
        ]
    ),
    .target(
        name: "AppCore",
        dependencies: ["AppCoreFFI"],
        path: "Sources/AppCore",
        // Generated code; Swift 5 mode keeps strict concurrency checks off it.
        swiftSettings: [.swiftLanguageMode(.v5)]
    ),
] : []

let package = Package(
    name: "IPAIDEditor",
    defaultLocalization: "en",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        // An xtool project should contain exactly one library product,
        // representing the main app.
        .library(
            name: "IPAIDEditor",
            targets: ["IPAIDEditor"]
        ),
    ],
    dependencies: [
        // Generates typed Swift (L10n.helloWorld) from the strings in
        // Sources/<App>/Resources at build time. Config: Sources/<App>/swiftgen.yml.
        .package(url: "https://github.com/SwiftGen/SwiftGenPlugin", from: "6.6.2"),
        // Reads and rewrites the IPA (zip) archives.
        .package(url: "https://github.com/weichsel/ZIPFoundation.git", exact: "0.9.20"),
    ],
    targets: rustTargets + [
        // IPA and provisioning-profile logic, kept apart from the UI so it can be tested.
        .target(
            name: "IPAEditorCore",
            dependencies: [.product(name: "ZIPFoundation", package: "ZIPFoundation")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "IPAEditorCoreTests",
            dependencies: ["IPAEditorCore", .product(name: "ZIPFoundation", package: "ZIPFoundation")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "IPAIDEditor",
            dependencies: hasRust ? ["IPAEditorCore", "AppCore"] : ["IPAEditorCore"],
            exclude: ["swiftgen.yml"],
            resources: [
                .process("Resources"),
            ],
            swiftSettings: [.swiftLanguageMode(.v5)],
            plugins: [
                .plugin(name: "SwiftGenPlugin", package: "SwiftGenPlugin"),
            ]
        ),
    ]
)
