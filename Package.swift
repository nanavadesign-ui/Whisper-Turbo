// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "WhisperTurbo",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/argmaxinc/WhisperKit.git", from: "1.1.1")
    ],
    targets: [
        .executableTarget(
            name: "WhisperTurbo",
            dependencies: [
                .product(name: "WhisperKit", package: "WhisperKit")
            ],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "WhisperTurboTests",
            dependencies: ["WhisperTurbo"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
