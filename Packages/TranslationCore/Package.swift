// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TranslationCore",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "TranslationCore", targets: ["TranslationCore"]),
        .library(name: "AppleTranslationProvider", targets: ["AppleTranslationProvider"]),
    ],
    targets: [
        // Platform-independent logic: providers, live translation, caching.
        // Must keep building on Linux and Windows so future ports can share it.
        .target(name: "TranslationCore"),

        // Apple's on-device Translation framework. Compiles to an empty module
        // on platforms without the framework.
        .target(name: "AppleTranslationProvider", dependencies: ["TranslationCore"]),

        .testTarget(name: "TranslationCoreTests", dependencies: ["TranslationCore"]),
    ]
)
