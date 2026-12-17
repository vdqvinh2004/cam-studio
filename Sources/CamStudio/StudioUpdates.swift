import AppKit
import CamKit

@MainActor enum StudioUpdates {
    static func controller(defaults: any CamPreferences, now: @escaping @MainActor () -> Date,
                           probe: @escaping @MainActor () -> any UpdateProbeDriver, installer: any UpdateInstalling,
                           version: String, installBlocker: @escaping @MainActor () -> String?) -> UpdateController {
        UpdateController(identity: CamStudioApp.identity,
                         safety: { UpdateSafety(installBlocker: installBlocker(), needsConsent: true) },
                         makeDriver: probe, installer: installer, defaults: defaults, now: now, currentVersion: version)
    }

    static func forRunningApp() -> UpdateController {
        let identity = CamStudioApp.identity
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        return controller(defaults: UserDefaults.standard, now: { .now },
                          probe: { GitHubReleaseFeed(identity: identity, currentVersion: version) },
                          installer: NoUpdateInstaller(), version: version) {
            if !NSDocumentController.shared.documents.isEmpty { return "documentsOpen" }
            // shortcut: keep installs closed until native quit, pre-swap recheck and rollback are qualified.
            return "installationNotQualified"
        }
    }

    static func describe(_ reason: String, waiting: Bool) -> String? {
        switch reason {
        case "documentsOpen": studioText("Close all documents before installing an update.")
        case "installationNotQualified": studioText("In-app installation has not been qualified for this build.")
        default: nil
        }
    }
}
