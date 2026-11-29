// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SteamAchievementManagerMac",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "SAMMac",
            path: "Sources/SAMMac"
        )
    ],
    swiftLanguageVersions: [.v5]
)
