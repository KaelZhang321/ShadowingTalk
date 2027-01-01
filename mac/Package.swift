// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ShadowingTalk",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "ShadowCore", targets: ["ShadowCore"]),
        .executable(name: "ShadowMac", targets: ["ShadowMac"]),
        .executable(name: "WordLexiconExport", targets: ["WordLexiconExport"])
    ],
    dependencies: [.package(path: "Vendor/FluidAudio")],
    targets: [
        .binaryTarget(
            name: "HarperFFI",
            path: "Vendor/HarperFFI.xcframework"
        ),
        .target(
            name: "ShadowCore",
            dependencies: ["HarperFFI"],
            resources: [.copy("Resources/anki_deck.json"), .copy("Resources/cmudict.dict")],
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .executableTarget(
            name: "ShadowMac",
            dependencies: ["ShadowCore", .product(name: "FluidAudio", package: "FluidAudio")],
            resources: [.copy("Resources/BrandLogo.png")],
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .executableTarget(
            name: "WordLexiconExport",
            dependencies: ["ShadowCore"]
        ),
        .testTarget(
            name: "ShadowCoreTests",
            dependencies: ["ShadowCore"]
        )
    ]
)
