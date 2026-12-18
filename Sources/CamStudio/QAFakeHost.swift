#if DEBUG
import AppKit
import CamKit
import Foundation
import StudioProviders

/// DEBUG-only QA host (T084). With `CAMSTUDIO_QA_FAKE_PROVIDER` set, the app uses an isolated defaults domain
/// with a ready, enabled and attested Claude scene route backed by the fake child, offers the review style
/// and opens the document named by `CAMSTUDIO_QA_FIXTURE_DOCUMENT`. Never compiled into release builds.
@MainActor enum QAFakeHost {
    static var isActive: Bool { QAFakeProvider.executableURL != nil }

    static func settings(applyLanguage: @escaping (CamLanguageChoice) -> Void) -> StudioSettings? {
        guard let status = QAFakeProvider.status() else { return nil }
        let suite = "com.camstudio.CamStudio.qa"
        UserDefaults().removePersistentDomain(forName: suite)
        let defaults = UserDefaults(suiteName: suite)!
        defaults.set(true, forKey: "studio.providerTermsRead")
        defaults.set([status.route.preferenceID], forKey: "studio.enabledProviderRoutes")
        defaults.set(true, forKey: "studio.providerBillingAttested.\(status.route.provider.rawValue)")
        let storage = FileManager.default.temporaryDirectory.appending(path: "camstudio-qa-providers", directoryHint: .isDirectory)
        let denied = ReviewProviderClient(plan: { _, _, _, _, _ in .failure(.denied) }, still: { _, _, _, _ in .failure(.denied) },
                                          sceneApproval: { claim, _ in
            await QAFakeProvider.run(claim.operation, consent: claim.consent)
                .map { ProviderSceneReply(operationID: claim.operation.id, payload: $0) }
        })
        let settings = StudioSettings(defaults: defaults, applyLanguage: applyLanguage, discover: { [status] },
                                      providerStorage: storage, providerClient: denied)
        Task { await settings.providers.refresh() }
        return settings
    }

    static func openFixtureDocument() {
        guard let path = ProcessInfo.processInfo.environment["CAMSTUDIO_QA_FIXTURE_DOCUMENT"] else { return }
        NSDocumentController.shared.openDocument(withContentsOf: URL(fileURLWithPath: path), display: true) { _, _, _ in }
    }
}
#endif
