// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Veil",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "VeilCore", targets: ["VeilCore"]),
        .executable(name: "Veil", targets: ["VeilApp"])
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.10.0")
    ],
    targets: [
        .target(
            name: "VeilCore",
            dependencies: [],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .executableTarget(
            name: "VeilApp",
            dependencies: [
                "VeilCore",
                .product(name: "Sparkle", package: "Sparkle")
            ],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .testTarget(
            name: "VeilCoreTests",
            dependencies: ["VeilCore"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
