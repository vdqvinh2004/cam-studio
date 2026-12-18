import StudioCore
import StudioProviders
import SwiftUI

struct ReviewProviderControls: View {
    let document: StudioDocument
    let settings: StudioSettings
    let session: ReviewSession
    let visuals: ReviewWorkspace.Visuals?
    @Environment(\.undoManager) private var undoManager
    @State private var provider: ProviderRoute?
    @State private var selectedPhotos: Set<String> = []
    @State private var proposal: ReviewSession.Proposal?
    @State private var issue: String?

    private var readyText: [ProviderRoute] {
        settings.providers.routes.map(\.route).filter { $0.capability == .text && canUse($0) }
    }
    private var stillRoute: ProviderRoute { ProviderRoute(provider: .codex, capability: .still)! }
    private var photos: [Asset] { document.package.graph.assets.filter { $0.kind == .photo && $0.isExportable } }
    private var hasPlan: Bool { document.activeEpisode?.shots.isEmpty == false }
    private var hasStillSlot: Bool {
        document.activeEpisode?.shots.contains { $0.visual.template == .productCard && $0.renderAssetDigest == nil } == true
    }

    var body: some View {
        Group {
            if readyText.isEmpty {
                LabeledContent(studioText("Planning provider"), value: studioText("No qualified route available"))
                Text(studioText("Review provider availability in Settings > Providers."))
            } else if !hasPlan {
                Picker(studioText("Planning provider"), selection: $provider) {
                    Text(studioText("Not selected")).tag(nil as ProviderRoute?)
                    ForEach(readyText, id: \.self) { route in
                        Text(route.provider.displayName).tag(Optional(route))
                    }
                }
                .disabled(session.isRunning)
                if !photos.isEmpty {
                    DisclosureGroup(studioText("Photo references for planning")) {
                        ForEach(photos, id: \.digest) { asset in
                            Toggle(String(format: studioText("Use photo %@"), String(asset.digest.prefix(12))), isOn: Binding(get: {
                                selectedPhotos.contains(asset.digest)
                            }, set: { on in
                                if on { selectedPhotos.insert(asset.digest) } else { selectedPhotos.remove(asset.digest) }
                            }))
                            .disabled(!selectedPhotos.contains(asset.digest) && selectedPhotos.count >= 8)
                        }
                    }
                    .disabled(session.isRunning)
                }
                Button(studioText("Review Planning Request…")) {
                    guard let provider, let visuals else { return }
                    stage { try session.preparePlan(via: provider, visuals: visuals, selectedPhotos: selectedPhotos, in: document) }
                }
                .disabled(provider.map(canUse) != true || visuals == nil || document.activeEpisode == nil || blocked)
            }
            if visuals == .codex, hasPlan {
                Button(studioText("Review Illustrative Still Request…")) {
                    stage { try session.prepareStill(in: document) }
                }
                .disabled(!canUse(stillRoute) || !hasStillSlot || blocked)
            }
            Text(studioText("Planning sends text only. A Codex illustration requires a separate request. Local visuals never send photos."))
                .foregroundStyle(.secondary)
            if session.isRunning {
                ProgressView(statusText)
                Button(studioText("Cancel Provider Request"), action: session.cancel)
                    .disabled(session.status == .cancelling)
            } else if let issue {
                Text(issue).accessibilityIdentifier("camstudio.review.providerIssue")
            } else if session.status != .idle {
                Text(statusText).accessibilityIdentifier("camstudio.review.providerOutcome")
            }
        }
        .task { await settings.providers.refresh() }
        .onChange(of: document.activeEpisode?.id) { selectedPhotos.removeAll() }
        .sheet(item: $proposal, onDismiss: session.dismissProposal) { request in
            VStack(alignment: .leading, spacing: 12) {
                Text(String(format: studioText("Send request to %@?"), request.operation.route.provider.displayName))
                    .font(.title2).accessibilityAddTraits(.isHeader)
                Text(studioText("This request can use your subscription quota. CamStudio does not authorize paid extras or another provider."))
                LabeledContent(studioText("Photo uploads"), value: studioText("None"))
                ScrollView {
                    Text(verbatim: request.operation.prompt)
                        .font(.system(.body, design: .monospaced)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .accessibilityLabel(studioText("Exact text to send"))
                HStack {
                    Spacer()
                    Button(studioText("Cancel"), role: .cancel) { proposal = nil; session.dismissProposal() }
                        .keyboardShortcut(.cancelAction)
                    Button(studioText("Send This Request")) {
                        guard let undoManager else { return }
                        session.confirm(request, in: document, undo: undoManager, client: settings.providers.client,
                                        activity: settings.providers.activity, authorize: authorization)
                        proposal = nil
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(blocked || !canUse(request.operation.route))
                }
            }
            .padding(20)
            .frame(minWidth: 460, idealWidth: 570, minHeight: 340, idealHeight: 500)
        }
    }

    private var blocked: Bool { undoManager == nil || settings.providers.activity.busy }

    private func canUse(_ route: ProviderRoute) -> Bool {
        authorization(route) != nil
    }

    private func authorization(_ route: ProviderRoute) -> ProviderAuthorization? {
        settings.providers.authorization(for: route, termsRead: !settings.showsTermsNotice)
    }

    private func stage(_ prepare: () throws -> ReviewSession.Proposal) {
        do { proposal = try prepare(); issue = nil }
        catch { issue = studioText("Couldn’t prepare the request. Check the accepted brief and selected photos.") }
    }

    private var statusText: String {
        switch session.status {
        case .idle: ""
        case .checkingBase: studioText("Checking the accepted project…")
        case .running: studioText("Provider request in progress…")
        case .receivingOutput: studioText("Receiving provider output…")
        case .cancelling: studioText("Cancelling and checking that provider work has stopped…")
        case .accepted: studioText("Provider result accepted into this project.")
        case .stale: studioText("The project changed before the result arrived. No result was accepted.")
        case .failure(let failure): failure.displayLabel
        }
    }
}

extension ProviderFailure {
    var displayLabel: String {
        switch self {
        case .missing: studioText("The CLI is no longer installed.")
        case .unsupported: studioText("The installed CLI cannot run this request safely.")
        case .signInNeeded: studioText("Sign in through the vendor’s CLI, then check again.")
        case .notCleared: studioText("This route is not enabled and qualified for this request.")
        case .denied: studioText("This operation was not authorized.")
        case .quotaBlocked: studioText("The subscription quota is exhausted. Check it with the vendor.")
        case .refused: studioText("The provider refused this request.")
        case .busy: studioText("Another provider request is still active.")
        case .providerUnavailable: studioText("The provider is unavailable. No result was accepted.")
        case .invalidOutput: studioText("The provider did not return a valid result for this project.")
        case .timeout: studioText("The provider request timed out. No result was accepted.")
        case .cancelled: studioText("The provider request was cancelled. No result was accepted.")
        case .unknownCompletion, .ownershipUncertain: studioText("Provider completion could not be verified. Requests remain blocked until ownership is resolved.")
        }
    }
}