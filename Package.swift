// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CamStudio",
    defaultLocalization: "en",
    platforms: [.macOS("27.0")],
    products: [
        .executable(name: "CamStudio", targets: ["CamStudio"]),
        .executable(name: "StudioCLI", targets: ["StudioCLI"]),
    ],
    dependencies: [.package(url: "https://github.com/vdqvinh2004/cam-kit.git", exact: "0.10.0")],
    targets: [
        .target(name: "StudioCore"),
        .target(name: "StudioProviders", dependencies: ["StudioCore"]),
        .target(name: "StudioLoudness"),
        .target(name: "StudioMedia", dependencies: ["StudioCore", "StudioLoudness"], exclude: ["VoiceRuntime", "CharacterRigProvenance.md"]),
        .target(name: "StudioProject", dependencies: ["StudioCore", "StudioMedia"]),
        .executableTarget(name: "StudioCLI", dependencies: ["StudioProject"]),
        .executableTarget(
            name: "CamStudio",
            dependencies: ["StudioCore", "StudioProviders", "StudioMedia", "StudioProject", .product(name: "CamKit", package: "cam-kit")],
            exclude: ["Info.plist", "Resources/AppIcon.icon", "AppIconProvenance.md"],
            resources: [.process("Resources/Localizable.xcstrings"), .process("Resources/StyleReleases.json")]
        ),
        .testTarget(name: "StudioCoreTests", dependencies: ["StudioCore"], exclude: ["Fixtures"]),
        .testTarget(name: "StudioProvidersTests", dependencies: ["StudioProviders"], exclude: ["Evidence"]),
        .testTarget(name: "StudioLoudnessTests", dependencies: ["StudioLoudness"]),
        .testTarget(name: "StudioMediaTests", dependencies: ["StudioMedia"], exclude: ["Evidence", "Fixtures"]),
        .testTarget(name: "StudioProjectTests", dependencies: ["StudioProject", "StudioCore"]),
        .testTarget(name: "StudioCLITests", dependencies: ["StudioCLI", "StudioProject"]),
        .testTarget(name: "CamStudioTests", dependencies: ["CamStudio"], exclude: ["Evidence"]),
        .testTarget(name: "StudioCLITests", dependencies: ["StudioCLI", "StudioProject", "StudioCore"]),
    ],
    swiftLanguageModes: [.v6]
)
