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
    let settings: StudioSettings = {
        let apply: (CamLanguageChoice) -> Void = { CamLanguage.isVietnamese = CamLanguage.resolve($0) }
        #if DEBUG
        if let qa = QAFakeHost.settings(applyLanguage: apply) { return qa }
        #endif
        return StudioSettings(applyLanguage: apply)
    }()
    lazy var updates = StudioUpdates.forRunningApp()

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if QAFakeHost.isActive { return }
        #endif
        _ = updates
        settings.showTermsNoticeIfNeeded()
    }
}
