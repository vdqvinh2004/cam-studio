import StudioProviders
import SwiftUI

struct ProviderRoutesPane: View {
    let settings: StudioSettings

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
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("camstudio.providers.\(status.route.preferenceID)")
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
