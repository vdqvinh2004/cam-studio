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
        let updates = controller(defaults: UserDefaults.standard, now: { .now },
                                 probe: { GitHubReleaseFeed(identity: identity, currentVersion: version) },
                                 installer: NoUpdateInstaller(), version: version) {
            blocker(activity: .shared, documentsOpen: !NSDocumentController.shared.documents.isEmpty)
        }
        observeActivity(StudioActivity.shared, refreshing: updates)
        return updates
    }

    /// Re-reads the install blocker whenever render, save or recovery work starts or ends.
    static func observeActivity(_ activity: StudioActivity, refreshing updates: UpdateController) {
        activity.observe { [weak updates] in Task { @MainActor in updates?.refreshSafety() } }
    }

    /// Active work always defers an install; unqualified in-app install stays closed after that.
    static func blocker(activity: StudioActivity, documentsOpen: Bool) -> String? {
        if let busy = activity.blockingReason { return busy }
        if documentsOpen { return "documentsOpen" }
        // shortcut: keep installs closed until native quit, pre-swap recheck and rollback are qualified.
        return "installationNotQualified"
    }

    static func describe(_ reason: String, waiting: Bool) -> String? {
        switch reason {
        case "recoveringProject": studioText("Wait for project recovery to finish before installing an update.")
        case "renderingDocument": studioText("Wait for the current render or export to finish before installing an update.")
        case "savingDocument": studioText("Wait for the project to finish saving before installing an update.")
        case "documentsOpen": studioText("Close all documents before installing an update.")
        case "installationNotQualified": studioText("In-app installation has not been qualified for this build.")
        default: nil
        }
    }
}
