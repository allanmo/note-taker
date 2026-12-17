// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "NoteTaker",
    platforms: [.macOS("26.0")],
    targets: [
        .executableTarget(
            name: "Transcribe",
            path: "Sources/Transcribe",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
