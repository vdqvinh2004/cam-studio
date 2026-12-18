#if DEBUG
import AppKit
import CamKit
import Foundation
import StudioCore
import StudioProviders

@MainActor enum QAFakeHost {
    static var isActive: Bool { CommandLine.arguments.contains("--t084-d1") }

    static func settings(applyLanguage: @escaping (CamLanguageChoice) -> Void) -> StudioSettings? {
        guard isActive else { return nil }
        let status = QAFakeProvider.status()
        let route = status.route
        let defaults = UserDefaults(suiteName: "com.camstudio.CamStudio.t084-d1")!
        defaults.set("english", forKey: "studio.language")
        defaults.set(true, forKey: "studio.providerTermsRead")
        defaults.set([route.preferenceID], forKey: "studio.enabledProviderRoutes")
        defaults.set(true, forKey: "studio.providerBillingAttested.\(route.provider.rawValue)")
        let scene = SceneV1(style: .review, palette: ["#101010", "#F0F0F0"],
                            background: .init(top: "p0", bottom: "p0"), nodes: [
            .init(id: "bg", kind: .rect, x: 0, y: 0, w: 1, h: 1, fill: "p0"),
            .init(id: "title", kind: .text, x: 0.5, y: 0.2, slot: .productName,
                  size: 0.08, color: "p0", align: .center, weight: .bold)
        ], camera: [.init(t: 0, scale: 1, x: 0, y: 0), .init(t: 1, scale: 1.05, x: 0.02, y: -0.01)])
        let payload = CommandLine.arguments.contains("--t084-invalid") ? Data(#"{"version":2}"#.utf8) : scene.canonicalBytes
        let client = ReviewProviderClient(plan: { _, _, _, _, _ in .failure(.denied) },
                                          still: { _, _, _, _ in .failure(.denied) }, sceneApproval: { claim, _ in
            guard QAFakeProvider.consume(claim.operation, consent: claim.consent) else { return .failure(.denied) }
            return .success(.init(operationID: claim.operation.id, payload: payload))
        })
        let storage = FileManager.default.temporaryDirectory.appending(path: "camstudio-t084-d1-providers", directoryHint: .isDirectory)
        let settings = StudioSettings(defaults: defaults, applyLanguage: applyLanguage, discover: { [status] },
                                      providerStorage: storage, providerClient: client)
        Task { await settings.providers.refresh() }
        return settings
    }
}
#endif
