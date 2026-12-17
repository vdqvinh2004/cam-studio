import CamKit
import UniformTypeIdentifiers

@main
struct CamStudioApp {
    static let projectType = UTType(exportedAs: "com.camstudio.project", conformingTo: .package)
    static let identity = CamAppIdentity(
        name: "CamStudio", bundleName: "CamStudio.app", bundleIdentifier: "com.camstudio.CamStudio",
        repository: "vdqvinh2004/cam-studio", assetPrefix: "CamStudio", folderName: "CamStudio"
    )

    // shortcut: Bundle/build entry point only, replace with the native DocumentGroup in T023.
    static func main() {}
}
