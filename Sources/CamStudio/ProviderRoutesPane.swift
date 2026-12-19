import StudioProviders
import SwiftUI

struct ProviderRoutesPane: View {
    let settings: StudioSettings
    @State private var selecting: ProviderRouteStatus?
    @State private var confirming: ProviderQualificationRequest?

    var body: some View {
        let providers = settings.providers
        if providers.routes.isEmpty {
            Text(studioText("Provider installations have not been checked."))
        }
        ForEach(providers.routes, id: \.route) { status in
            let vendor = status.route.provider
            let termsRead = settings.termsRead(for: vendor)
            VStack(alignment: .leading, spacing: 5) {
                Text(String(format: studioText("%@ — %@"), status.route.provider.displayName, status.route.capabilityLabel))
                    .font(.headline)
                Text(status.availability.displayLabel)
                if let version = status.version {
                    Text(String(format: studioText("Installed version label: %@"), version))
                }
                Text(status.reason.recovery).font(.caption).foregroundStyle(.secondary)
                Link(studioText("Read Provider Terms"), destination: status.termsURL)
                    .accessibilityLabel(String(format: studioText("%@ terms"), status.route.provider.displayName))
                if vendor == .pi {
                    Link(studioText("OpenCode Go terms"), destination: ProviderVendor.opencode.termsURL)
                    if !termsRead && !settings.showsTermsNotice {
                        Button(studioText("Review Provider Terms…")) { settings.showTermsNoticeIfNeeded(for: .pi) }
                    }
                }
                Toggle(studioText("Allow requests on this route"), isOn: Binding(get: {
                    providers.isEnabled(status.route)
                }, set: { providers.setEnabled($0, for: status.route) }))
                .disabled(!termsRead)
                .accessibilityHint(studioText("Enabling a route does not qualify it or send a request."))
                if providers.showsBillingAttestation(for: status) {
                    Link(studioText("Review vendor billing"), destination: status.route.provider.billingURL)
                    Toggle(vendor.billingAttestationLabel, isOn: Binding(get: {
                        providers.hasBillingAttestation(for: status.route.provider)
                    }, set: { providers.setBillingAttestation($0, for: status.route.provider) }))
                    .toggleStyle(.checkbox)
                    .disabled(!termsRead)
                    .accessibilityHint(studioText("Turn off extra usage and automatic credit purchases. Do not continue if the CLI can still spend existing paid credits."))
                }
                if providers.canQualify(status, termsRead: termsRead) {
                    Button(studioText("Check this version…")) { selecting = status }
                        .disabled(selecting != nil)
                }
                if let phase = providers.qualification(for: status) {
                    switch phase {
                    case .preparing, .running:
                        ProgressView(phase.statusLabel)
                    case .passed, .failed:
                        Text(phase.statusLabel)
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("camstudio.providers.\(status.route.preferenceID)")
        }
        if let block = providers.admission.blockedReason {
            VStack(alignment: .leading, spacing: 5) {
                if providers.admissionRecovery != .blocked(block) {
                    Text(providerAdmissionMessage(block))
                        .accessibilityIdentifier("camstudio.providers.admissionBlocked")
                }
                Button(studioText("Check for Stuck Request")) {
                    Task { await providers.checkForStuckRequest() }
                }
                .accessibilityIdentifier("camstudio.providers.checkStuck")
            }
            .accessibilityElement(children: .contain)
        }
        if let result = providers.admissionRecovery {
            Text(providerAdmissionResultText(result))
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("camstudio.providers.checkStuckResult")
        }
        if settings.showsTermsNotice {
            Button(studioText("Review Provider Terms…")) { settings.showTermsNoticeIfNeeded() }
        }
        if providers.isChecking { ProgressView(studioText("Checking local CLI installations…")) }
        Button(studioText("Check Local Installations")) { Task { await providers.refresh() } }
            .disabled(providers.isChecking)
            .task { await providers.refresh() }
        .task(id: selecting) {
            guard let selecting else { return }
            let request = await providers.prepareQualification(selecting, termsRead: settings.termsRead(for: selecting.route.provider))
            guard !Task.isCancelled else { return }
            confirming = request
            self.selecting = nil
        }
        .sheet(item: $confirming, onDismiss: providers.dismissQualification) { request in
            QualificationConfirmation(settings: settings, request: request)
        }
        .onDisappear { selecting = nil; providers.dismissQualification() }
    }
}

private struct QualificationConfirmation: View {
    let settings: StudioSettings
    let request: ProviderQualificationRequest
    @Environment(\.dismiss) private var dismiss
    @State private var billingAttested = false
    @State private var check: Task<Void, Never>?

    var body: some View {
        let identity = request.identity
        let providers = settings.providers
        let vendor = request.operation.route.provider
        let termsRead = settings.termsRead(for: vendor)
        VStack(alignment: .leading, spacing: 12) {
            Text(studioText("Check this version?")).font(.title2).accessibilityAddTraits(.isHeader)
            Text(verbatim: "\(vendor.displayName) \(identity.version)").font(.headline)
            LabeledContent { Text(verbatim: identity.executableURL.path) } label: { Text(studioText("Executable")) }
                .textSelection(.enabled)
            LabeledContent { Text(verbatim: identity.sha256).monospaced() } label: { Text(verbatim: "SHA-256") }
                .textSelection(.enabled)
            Text(studioText("This check sends the test prompt below once and may use your included quota. No project data or attachments are sent."))
            Text(verbatim: request.operation.prompt).font(.callout.monospaced()).textSelection(.enabled)
            Link(studioText("Review vendor billing"), destination: vendor.billingURL)
            Text(studioText("Turn off extra usage and automatic credit purchases. Do not continue if the CLI can still spend existing paid credits."))
                .foregroundStyle(.secondary)
            Toggle(vendor.billingAttestationLabel, isOn: $billingAttested)
                .toggleStyle(.checkbox)
                .disabled(check != nil)
            HStack {
                if check != nil { ProgressView(studioText("Checking this version…")) }
                Spacer()
                Button(studioText("Cancel"), role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(studioText("Run One Check")) {
                    let attestation = billingAttested
                    check = Task {
                        await providers.qualify(request, termsRead: termsRead, billingAttested: attestation)
                        if !Task.isCancelled { dismiss() }
                    }
                }
                .disabled(check != nil || !billingAttested || !providers.canConfirm(request, termsRead: termsRead))
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 530)
        .onDisappear { check?.cancel() }
    }
}
