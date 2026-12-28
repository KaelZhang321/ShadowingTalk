// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ParrotShadowingMac",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "ShadowCore", targets: ["ShadowCore"]),
        .executable(name: "ShadowMac", targets: ["ShadowMac"])
    ],
    targets: [
        .target(
            name: "ShadowCore",
            resources: [.copy("Resources/anki_deck.json")]
        ),
        .executableTarget(
            name: "ShadowMac",
            dependencies: ["ShadowCore"]
        ),
        .testTarget(
            name: "ShadowCoreTests",
            dependencies: ["ShadowCore"]
        )
    ]
)
