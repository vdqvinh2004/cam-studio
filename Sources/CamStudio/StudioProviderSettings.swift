import Foundation
import StudioProviders

@MainActor @Observable final class StudioProviderSettings {
    let activity = ProviderActivity()
    let client: ReviewProviderClient
    private let defaults: UserDefaults
    private let discover: @Sendable () async -> [ProviderRouteStatus]
    private var enabled: Set<String>
    private(set) var routes: [ProviderRouteStatus] = []
    private(set) var isChecking = false
    private(set) var qualifications: [ProviderRoute: Qualification] = [:]
    private let qualifier: Qualifier

    enum Qualification: Equatable { case running, passed, failed(ProviderFailure) }

    /// Runs one consented local probe and stores the result through the Providers API. Nothing else calls it.
    typealias Qualifier = @Sendable (ProviderRoute, ProviderAuthorization) async -> Result<Void, ProviderFailure>

    static let installedQualifier: Qualifier = { route, authorization in
        let support = URL.applicationSupportDirectory.appending(path: "CamStudio", directoryHint: .isDirectory)
        let service = ProviderQualificationService(storage: support)
        switch await service.prepare(route, authorization: authorization) {
        case .failure(let failure): return .failure(failure)
        case .success(let request):
            return await service.qualify(request, authorization: authorization, consent: ProviderConsent(approving: request.operation)).map { _ in }
        }
    }

    init(defaults: UserDefaults, discover: @escaping @Sendable () async -> [ProviderRouteStatus] = { await ProviderDetection().discover() },
         qualifier: @escaping Qualifier = StudioProviderSettings.installedQualifier) {
        self.defaults = defaults
        self.discover = discover
        self.qualifier = qualifier
        enabled = Set(defaults.stringArray(forKey: "studio.enabledProviderRoutes") ?? [])
        let support = URL.applicationSupportDirectory.appending(path: "CamStudio", directoryHint: .isDirectory)
        client = .installed(storage: support)
    }

    func refresh() async {
        guard !isChecking else { return }
        isChecking = true
        defer { isChecking = false }
        let discovered = await discover()
        guard !Task.isCancelled else { return }
        routes = discovered
    }

    func canQualify(_ status: ProviderRouteStatus, termsRead: Bool) -> Bool {
        status.route.capability == .text && status.availability == .detected && termsRead && isEnabled(status.route)
            && [.versionUnverified, .qualificationMissing].contains(status.reason) && qualifications[status.route] != .running
    }

    /// Call only from the affirmative confirmation button. Confirmation states the one fixed request and no paid fallback.
    func qualify(_ status: ProviderRouteStatus, termsRead: Bool) async {
        guard canQualify(status, termsRead: termsRead) else { return }
        let route = status.route
        qualifications[route] = .running
        let authorization = ProviderAuthorization(route: route, termsRead: termsRead, enabled: isEnabled(route), paidFallbackDisabled: true)
        switch await qualifier(route, authorization) {
        case .success:
            qualifications[route] = .passed
            await refresh()
        case .failure(let failure):
            qualifications[route] = .failed(failure)
        }
    }

    func isEnabled(_ route: ProviderRoute) -> Bool { enabled.contains(route.preferenceID) }

    func setEnabled(_ on: Bool, for route: ProviderRoute) {
        if on { enabled.insert(route.preferenceID) } else { enabled.remove(route.preferenceID) }
        defaults.set(enabled.sorted(), forKey: "studio.enabledProviderRoutes")
    }

    func canUse(_ route: ProviderRoute, termsRead: Bool) -> Bool {
        termsRead && isEnabled(route) && routes.contains { $0.route == route && $0.availability == .ready }
    }
}

extension ProviderVendor {
    var displayName: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex"
        case .opencode: "OpenCode"
        }
    }
}

extension ProviderRoute {
    var preferenceID: String { "\(provider.rawValue).\(capability.rawValue)" }
    var capabilityLabel: String {
        switch capability {
        case .text: studioText("Text planning")
        case .still: studioText("Illustrative stills")
        }
    }
}

extension ProviderAvailability {
    var displayLabel: String {
        switch self {
        case .missing: studioText("Not installed")
        case .detected: studioText("Detected — not ready")
        case .unsupported: studioText("Unsupported")
        case .notCleared: studioText("Not qualified")
        case .signInNeeded: studioText("Sign-in needed")
        case .ready: studioText("Ready")
        case .quotaBlocked: studioText("Quota blocked")
        }
    }
}

extension ProviderStatusReason {
    var recovery: String {
        switch self {
        case .notInstalled: studioText("Install the CLI from its vendor. CamStudio does not install providers.")
        case .untrustedInstallation: studioText("The installation could not be verified. Check the installer and file permissions.")
        case .architectureUnverified: studioText("The CLI architecture could not be verified. Use the vendor’s Apple Silicon build.")
        case .unsupportedArchitecture: studioText("This CLI architecture is unsupported. Use the vendor’s Apple Silicon build.")
        case .versionUnverified: studioText("This CLI version has not been verified. Check for a supported installation.")
        case .unsupportedVersion: studioText("This CLI version is too old for this route. Update using the vendor’s instructions.")
        case .qualificationMissing: studioText("This route has no passing local safety qualification.")
        case .termsUnverified: studioText("Review the provider terms before enabling this route.")
        case .capabilityUnverified: studioText("This capability has not been verified for the installed CLI.")
        case .stdinUnavailable: studioText("This route cannot send prompts privately over standard input.")
        case .isolationUnverified: studioText("CamStudio cannot verify the isolation required for this route.")
        case .accountUnverified: studioText("CamStudio cannot verify an eligible account for this route.")
        case .vendorSignInRequired: studioText("Sign in through the vendor’s CLI, then check again.")
        case .billingUnverified: studioText("Subscription-only billing could not be verified. No request will be sent.")
        case .paidExtrasPossible: studioText("This route may incur extra charges. No request will be sent.")
        case .quotaUnverified: studioText("Available subscription quota could not be verified.")
        case .quotaExhausted: studioText("The subscription quota is exhausted. Check it with the vendor.")
        case .none: studioText("Requests still require separate confirmation.")
        }
    }
}