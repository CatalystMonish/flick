// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Flick",
    platforms: [.macOS(.v26)],
    targets: [
        .binaryTarget(name: "whisper", path: "Vendor/whisper.xcframework"),
        .executableTarget(
            name: "Flick",
            dependencies: ["whisper"],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
    ]
)
