// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Schnaps",
    platforms: [.macOS(.v15)],
    products: [.executable(name: "Schnaps", targets: ["Schnaps"])],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1"),
        .package(url: "https://github.com/gabriel/swift-settings-ui.git", revision: "0c3081266a5c22d39e553fc7194e951dbdc71a0c")
    ],
    targets: [
        .target(name: "MeasurementCore"),
        .executableTarget(
            name: "Schnaps",
            dependencies: [
                "MeasurementCore",
                .product(name: "Sparkle", package: "Sparkle"),
                .product(name: "SettingsUI", package: "swift-settings-ui")
            ],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .testTarget(name: "MeasurementCoreTests", dependencies: ["MeasurementCore"]),
        .testTarget(name: "SchnapsTests", dependencies: ["Schnaps"])
    ]
)
