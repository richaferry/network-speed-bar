// swift-tools-version:5.9
// Lets you open the project in Xcode (File > Open > Package.swift) or run `swift build`.
// For a real .app bundle (icon, Open at Login, no Dock icon), use ./build.sh.
import PackageDescription

let package = Package(
    name: "NetworkSpeedBar",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "NetworkSpeedBar",
            path: "Sources"
        ),
    ]
)
