// swift-tools-version:5.9
import PackageDescription
let package = Package(
    name: "scene-render",
    platforms: [.macOS(.v13)],
    targets: [.executableTarget(name: "scene-render", path: "Sources/scene-render")]
)
