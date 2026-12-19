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
    name: "MyApp",
    defaultLocalization: "en",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        // An xtool project should contain exactly one library product,
        // representing the main app.
        .library(
            name: "MyApp",
            targets: ["MyApp"]
        ),
    ],
    dependencies: [
        // Generates typed Swift (L10n.helloWorld) from the strings in
        // Sources/<App>/Resources at build time. Config: Sources/<App>/swiftgen.yml.
        .package(url: "https://github.com/SwiftGen/SwiftGenPlugin", from: "6.6.2"),
    ],
    targets: rustTargets + [
        .target(
            name: "MyApp",
            dependencies: hasRust ? ["AppCore"] : [],
            exclude: ["swiftgen.yml"],
            resources: [
                .process("Resources"),
            ],
            plugins: [
                .plugin(name: "SwiftGenPlugin", package: "SwiftGenPlugin"),
            ]
        ),
    ]
)
