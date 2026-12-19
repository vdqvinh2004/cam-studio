import Foundation
import StudioProviders

@MainActor @Observable final class StudioProviderSettings {
    let activity = ProviderActivity()
    let client: ReviewProviderClient
    private let defaults: UserDefaults
    private let discover: @Sendable () async -> [ProviderRouteStatus]
    private var enabled: Set<String>
    private var billingAttestations: Set<ProviderVendor>
    private(set) var routes: [ProviderRouteStatus] = []
    private(set) var admission: ProviderAdmissionCheck = .clear
    private(set) var admissionRecovery: ProviderAdmissionRecovery?
    private var admissionTask: Task<ProviderAdmissionRecovery, Never>?
    private(set) var isChecking = false
    private var qualifications: [ProviderRoute: (identity: ProviderCLIIdentity, phase: Qualification)] = [:]
    private var pendingQualificationID: UUID?
    private let qualificationClient: QualificationClient
    private let storage: URL

    enum Qualification: Equatable { case preparing, running, passed, failed(ProviderFailure) }

    struct QualificationClient: Sendable {
        let prepare: @Sendable (ProviderRoute) async -> Result<ProviderQualificationRequest, ProviderFailure>
        let run: @Sendable (ProviderQualificationRequest, ProviderAuthorization, ProviderConsent) async -> Result<Void, ProviderFailure>
    }

    init(defaults: UserDefaults, discover: @escaping @Sendable () async -> [ProviderRouteStatus] = { await ProviderDetection().discover() },
         storage: URL = URL.applicationSupportDirectory.appending(path: "CamStudio", directoryHint: .isDirectory),
         qualificationClient: QualificationClient? = nil, client: ReviewProviderClient? = nil) {
        self.defaults = defaults
        self.discover = discover
        self.storage = storage
        let service = ProviderQualificationService(storage: storage)
        self.qualificationClient = qualificationClient ?? QualificationClient(prepare: { await service.prepare($0) }, run: {
            await service.qualify($0, authorization: $1, consent: $2).map { _ in }
        })
        enabled = Set(defaults.stringArray(forKey: "studio.enabledProviderRoutes") ?? [])
        billingAttestations = Set(ProviderVendor.allCases.filter { defaults.bool(forKey: Self.billingAttestationKey($0)) })
        self.client = client ?? .installed(storage: storage)
    }

    func refresh() async {
        admission = ProviderAdmission.check(storage: storage)
        admissionRecovery = nil
        guard !isChecking else { return }
        isChecking = true
        defer { isChecking = false }
        let discovered = await discover()
        guard !Task.isCancelled else { return }
        routes = discovered
    }

    @discardableResult
    func checkForStuckRequest() async -> ProviderAdmissionRecovery {
        if let admissionTask { return await admissionTask.value }
        let task = Task.detached { [storage] in ProviderAdmission.recover(storage: storage) }
        admissionTask = task
        defer { admissionTask = nil }
        let result = await task.value
        admissionRecovery = result
        switch result {
        case .clear, .recovered: admission = .clear
        case .active: admission = .active
        case .blocked(let block): admission = .blocked(block)
        }
        return result
    }

    func qualification(for status: ProviderRouteStatus) -> Qualification? {
        guard let value = qualifications[status.route], value.identity == status.cliIdentity else { return nil }
        return value.phase
    }

    func canQualify(_ status: ProviderRouteStatus, termsRead: Bool) -> Bool {
        [.text, .scene].contains(status.route.capability) && status.availability == .detected && status.cliIdentity != nil
            && termsRead && isEnabled(status.route) && [.versionUnverified, .qualificationMissing].contains(status.reason)
            && qualifications[status.route]?.phase != .preparing && qualifications[status.route]?.phase != .running
            && qualification(for: status) != .passed
    }

    func prepareQualification(_ status: ProviderRouteStatus, termsRead: Bool) async -> ProviderQualificationRequest? {
        guard let identity = status.cliIdentity, pendingQualificationID == nil, routes.contains(status),
              canQualify(status, termsRead: termsRead) else { return nil }
        let route = status.route
        qualifications[route] = (identity, .preparing)
        defer { if qualifications[route]?.phase == .preparing { qualifications[route] = nil } }
        let result = await qualificationClient.prepare(route)
        guard !Task.isCancelled, pendingQualificationID == nil, routes.contains(status), isEnabled(route) else { return nil }
        switch result {
        case .success(let request) where request.identity == identity && request.operation.route == route:
            pendingQualificationID = request.id
            return request
        case .success:
            qualifications[route] = (identity, .failed(.notCleared))
        case .failure(let failure):
            qualifications[route] = (identity, .failed(failure))
        }
        return nil
    }

    func dismissQualification() { pendingQualificationID = nil }

    func canConfirm(_ request: ProviderQualificationRequest, termsRead: Bool) -> Bool {
        pendingQualificationID == request.id && routes.contains {
            $0.route == request.operation.route && $0.cliIdentity == request.identity && canQualify($0, termsRead: termsRead)
        }
    }

    /// Cross the launch boundary only for the displayed request and a fresh billing attestation.
    func qualify(_ request: ProviderQualificationRequest, termsRead: Bool, billingAttested: Bool) async {
        guard !Task.isCancelled, billingAttested, canConfirm(request, termsRead: termsRead) else { return }
        pendingQualificationID = nil
        let route = request.operation.route
        setBillingAttestation(true, for: route.provider)
        guard ReviewProviderClient.prepareStorage(storage) else {
            qualifications[route] = (request.identity, .failed(.ownershipUncertain))
            return
        }
        qualifications[route] = (request.identity, .running)
        let authorization = ProviderAuthorization(route: route, termsRead: termsRead, enabled: isEnabled(route),
                                                  paidFallbackDisabled: billingAttested, cliIdentity: request.identity)
        switch await qualificationClient.run(request, authorization, ProviderConsent(approving: request.operation)) {
        case .success:
            qualifications[route] = (request.identity, .passed)
            await refresh()
        case .failure(let failure):
            qualifications[route] = (request.identity, .failed(failure))
        }
    }

    func hasBillingAttestation(for vendor: ProviderVendor) -> Bool { billingAttestations.contains(vendor) }

    func setBillingAttestation(_ confirmed: Bool, for vendor: ProviderVendor) {
        if confirmed { billingAttestations.insert(vendor) } else { billingAttestations.remove(vendor) }
        defaults.set(confirmed, forKey: Self.billingAttestationKey(vendor))
    }

    private static func billingAttestationKey(_ vendor: ProviderVendor) -> String { "studio.providerBillingAttested.\(vendor.rawValue)" }

    func showsBillingAttestation(for status: ProviderRouteStatus) -> Bool {
        status.route.capability == .scene
            || routes.first(where: { $0.route.provider == status.route.provider && $0.availability == .ready }) == status
    }

    func isEnabled(_ route: ProviderRoute) -> Bool { enabled.contains(route.preferenceID) }

    func setEnabled(_ on: Bool, for route: ProviderRoute) {
        if on { enabled.insert(route.preferenceID) } else { enabled.remove(route.preferenceID) }
        defaults.set(enabled.sorted(), forKey: "studio.enabledProviderRoutes")
    }

    func authorization(for route: ProviderRoute, termsRead: Bool) -> ProviderAuthorization? {
        let enabled = isEnabled(route)
        let billingAttested = hasBillingAttestation(for: route.provider)
        guard termsRead, enabled, billingAttested,
              let identity = routes.first(where: { $0.route == route && $0.availability == .ready })?.cliIdentity else { return nil }
        return ProviderAuthorization(route: route, termsRead: termsRead, enabled: enabled, paidFallbackDisabled: billingAttested,
                                     cliIdentity: identity)
    }

    func canUse(_ route: ProviderRoute, termsRead: Bool) -> Bool {
        authorization(for: route, termsRead: termsRead) != nil
    }
}

extension StudioProviderSettings.Qualification {
    var statusLabel: String {
        switch self {
        case .preparing: studioText("Identifying the installed CLI…")
        case .running: studioText("Checking this version…")
        case .passed: studioText("This version passed the local check.")
        case .failed(let failure): failure.displayLabel
        }
    }
}

extension ProviderVendor {
    var billingURL: URL {
        switch self {
        case .claude: URL(string: "https://support.claude.com/en/articles/12429409-manage-usage-credits-for-paid-claude-plans")!
        case .codex: URL(string: "https://help.openai.com/en/articles/12642688-using-credits-for-flexible-usage-in-chatgpt-personal-plans")!
        case .opencode: URL(string: "https://opencode.ai/docs/console/billing")!
        case .pi: URL(string: "https://opencode.ai/docs/console/go/#usage-beyond-limits")!
        }
    }

    var displayName: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex"
        case .opencode: "OpenCode"
        case .pi: "Pi"
        }
    }

    var billingAttestationLabel: String {
        if self == .pi { return studioText("I have an active OpenCode Go subscription and have turned off Use balance.") }
        return studioText("My plan cannot spend paid credits or incur extra usage charges.")
    }
}

extension ProviderRoute {
    var preferenceID: String { "\(provider.rawValue).\(capability.rawValue)" }
    var capabilityLabel: String {
        switch capability {
        case .text: studioText("Text planning")
        case .still: studioText("Illustrative stills")
        case .scene: studioText("Scene")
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
