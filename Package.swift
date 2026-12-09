// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Lorewright",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "LorewrightCore", path: "Sources/LorewrightCore"),
        .executableTarget(name: "lw-check", dependencies: ["LorewrightCore"], path: "Sources/lw-check"),
        .executableTarget(name: "Lorewright", dependencies: ["LorewrightCore"], path: "Sources/Lorewright"),
    ]
)
