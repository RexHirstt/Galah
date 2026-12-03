// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Galah",
    platforms: [.macOS(.v14)],
    dependencies: [
        // On-device Parakeet speech recognition through Core ML (Apache-2.0).
        .package(url: "https://github.com/FluidInference/FluidAudio.git", from: "0.18.4"),
    ],
    targets: [
        .executableTarget(
            name: "Galah",
            dependencies: [.product(name: "FluidAudio", package: "FluidAudio")],
            path: "Sources/Galah",
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .testTarget(
            name: "GalahTests",
            dependencies: ["Galah"],
            path: "Tests/GalahTests"
        ),
    ],
    swiftLanguageModes: [.v5]
)
