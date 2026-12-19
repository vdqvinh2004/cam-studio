import AppKit
import CamKit
import SwiftUI
import UniformTypeIdentifiers

@main
struct CamStudioApp: App {
    nonisolated static let projectType = UTType(exportedAs: "com.camstudio.project", conformingTo: .package)
    nonisolated static let identity = CamAppIdentity(
        name: "CamStudio", bundleName: "CamStudio.app", bundleIdentifier: "com.camstudio.CamStudio",
        repository: "vdqvinh2004/cam-studio", assetPrefix: "CamStudio", folderName: "CamStudio"
    )

    @NSApplicationDelegateAdaptor private var lifecycle: StudioLifecycle

    var body: some Scene {
        DocumentGroup { (document: StudioDocument) in
            ReviewView(document: document, settings: lifecycle.settings)
                .onChange(of: document.configuration?.fileURL, initial: true) { _, url in
                    document.observeSaveCoordination(at: url)
                }
        } makeDocument: { configuration, _ in
            StudioDocument(configuration: configuration)
        }
        .commands {
            CamMenus.DocumentCommands(appName: Self.identity.name, onAbout: {
                CamAbout.show(tagline: studioText("Create bilingual product reviews."), link: Self.identity.repositoryURL)
            }, onCheckForUpdates: {
                lifecycle.settings.show(.updates, updates: lifecycle.updates)
                lifecycle.updates.check()
            }, onSettings: {
                lifecycle.settings.show(updates: lifecycle.updates)
            })
            ReviewCommands()
        }
    }
}

@MainActor final class StudioLifecycle: NSObject, NSApplicationDelegate {
    let settings = StudioSettings(applyLanguage: { CamLanguage.isVietnamese = CamLanguage.resolve($0) })
    lazy var updates = StudioUpdates.forRunningApp()

    func applicationDidFinishLaunching(_ notification: Notification) {
        _ = updates
        settings.showTermsNoticeIfNeeded()
    }
}
