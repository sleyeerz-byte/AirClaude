// swift-tools-version: 6.0
// Build the iPhone app WITHOUT a Mac (Windows via WSL, or Linux) with xtool:
// https://github.com/xtool-org/xtool — see "Windows" in the README.
// On a Mac you can keep using Xcode (project.yml / AirClaude.xcodeproj) instead.
import PackageDescription

let package = Package(
    name: "AirClaude",
    platforms: [.iOS(.v17)],
    products: [
        .library(name: "AirClaude", targets: ["AirClaude"]),
    ],
    targets: [
        .target(
            name: "AirClaude",
            path: "AirClaude",
            exclude: ["Info.plist", "Assets.xcassets"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
