import StudioProviders
import SwiftUI

struct ProviderRoutesPane: View {
    let settings: StudioSettings
    @State private var confirming: ProviderRouteStatus?

    var body: some View {
        let providers = settings.providers
        if providers.routes.isEmpty {
            Text(studioText("Provider installations have not been checked."))
        }
        ForEach(providers.routes, id: \.route) { status in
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
                Toggle(studioText("Allow requests on this route"), isOn: Binding(get: {
                    providers.isEnabled(status.route)
                }, set: { providers.setEnabled($0, for: status.route) }))
                .disabled(settings.showsTermsNotice)
                .accessibilityHint(studioText("Enabling a route does not qualify it or send a request."))
                if providers.canQualify(status, termsRead: !settings.showsTermsNotice) {
                    Button(studioText("Check this version…")) { confirming = status }
                }
                switch providers.qualifications[status.route] {
                case .running: ProgressView(studioText("Checking this version…"))
                case .passed: Text(studioText("This version passed the local check."))
                case .failed: Text(studioText("This version did not pass the local check. The route stays unavailable."))
                case nil: EmptyView()
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("camstudio.providers.\(status.route.preferenceID)")
        }
        EmptyView().confirmationDialog(studioText("Check this version?"), isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
                                       presenting: confirming) { status in
            Button(studioText("Run One Check")) { Task { await providers.qualify(status, termsRead: !settings.showsTermsNotice) } }
            Button(studioText("Cancel"), role: .cancel) {}
        } message: { _ in
            Text(studioText("CamStudio will run the installed CLI once with a fixed test prompt that contains none of your project. It uses your subscription only, with no paid extras. The result is remembered for this exact version."))
        }
        if settings.showsTermsNotice {
            Button(studioText("Review Provider Terms…")) { settings.showTermsNoticeIfNeeded() }
        }
        if providers.isChecking { ProgressView(studioText("Checking local CLI installations…")) }
        Button(studioText("Check Local Installations")) { Task { await providers.refresh() } }
            .disabled(providers.isChecking)
            .task { await providers.refresh() }
    }
}
