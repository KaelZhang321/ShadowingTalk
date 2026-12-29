// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ShadowingTalk",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "ShadowCore", targets: ["ShadowCore"]),
        .executable(name: "ShadowMac", targets: ["ShadowMac"])
    ],
    targets: [
        .target(
            name: "ShadowCore",
            resources: [.copy("Resources/anki_deck.json")],
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .executableTarget(
            name: "ShadowMac",
            dependencies: ["ShadowCore"],
            resources: [.copy("Resources/BrandLogo.png")],
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .testTarget(
            name: "ShadowCoreTests",
            dependencies: ["ShadowCore"]
        )
    ]
)
