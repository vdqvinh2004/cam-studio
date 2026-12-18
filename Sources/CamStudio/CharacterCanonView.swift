import CamKit
import Foundation
import StudioCore
import StudioProviders
import SwiftUI

/// App-side adapter for the one-call character proposal. Tests inject a stub client; production uses
/// the installed text runner with the same private storage as the rest of the provider UI.
struct CharacterProposeClient: Sendable {
    let run: @Sendable (ProviderOperation, ProviderConsent, ProviderAuthorization,
                        @escaping @Sendable (ProviderProgress) -> Void) async -> Result<CharacterDefinition, ProviderFailure>

    static func installed(storage: URL = URL.applicationSupportDirectory.appending(path: "CamStudio", directoryHint: .isDirectory)) -> Self {
        let service = CharacterPropose(storage: storage)
        return Self(run: { operation, consent, authorization, progress in
            guard ReviewProviderClient.prepareStorage(storage) else { return .failure(.ownershipUncertain) }
            return await service.characterPropose(operation, consent: consent, authorization: authorization, progress: progress)
        })
    }
}

/// Display values are drawn only from the shipped base character's bounded choices.
enum CharacterDisplay {
    static let base = CharacterBase.host

    static func proportionText(_ definition: CharacterDefinition) -> String {
        base.proportions.keys.sorted().compactMap { key in
            guard let value = definition.proportions[key] else { return nil }
            return "\(key): \(value.formatted(.number.precision(.fractionLength(2))))"
        }.joined(separator: ", ")
    }

    static func paletteText(_ definition: CharacterDefinition) -> String {
        base.paletteSlots.sorted().compactMap { slot in
            definition.palette[slot].map { "\(slot): \($0)" }
        }.joined(separator: ", ")
    }

    static func outfitText(_ definition: CharacterDefinition) -> String {
        base.outfit.keys.sorted().compactMap { slot in
            guard let value = definition.outfit[slot], base.outfit[slot]?.contains(value) == true else { return nil }
            return "\(slot): \(value)"
        }.joined(separator: ", ")
    }

    static func poses(_ definition: CharacterDefinition) -> [String] {
        definition.poses.filter(base.poses.contains)
    }

    static func expressions(_ definition: CharacterDefinition) -> [String] {
        definition.expressions.filter(base.expressions.contains)
    }

    static func summary(_ definition: CharacterDefinition) -> String {
        "\(definition.name) — \(definition.base)"
    }

    static func fullText(_ definition: CharacterDefinition) -> String {
        [
            "\(studioText("Name")): \(definition.name)",
            "\(studioText("Base character")): \(definition.base)",
            "\(studioText("Proportions")): \(proportionText(definition))",
            "\(studioText("Palette")): \(paletteText(definition))",
            "\(studioText("Outfit")): \(outfitText(definition))",
            "\(studioText("Poses")): \(poses(definition).joined(separator: ", "))",
            "\(studioText("Expressions")): \(expressions(definition).joined(separator: ", "))",
        ].joined(separator: "; ")
    }

    static func baseChoices() -> [(label: String, value: String)] {
        [
            (studioText("Base character"), base.id),
            (studioText("Proportions"), base.proportions.keys.sorted().map { key in
                let range = base.proportions[key]!
                return "\(key): \(range.lowerBound)...\(range.upperBound)"
            }.joined(separator: ", ")),
            (studioText("Palette slots"), base.paletteSlots.sorted().joined(separator: ", ")),
            (studioText("Outfit choices"), base.outfit.keys.sorted().map { key in
                "\(key): \((base.outfit[key] ?? []).sorted().joined(separator: ", "))"
            }.joined(separator: "; ")),
            (studioText("Poses"), base.poses.sorted().joined(separator: ", ")),
            (studioText("Expressions"), base.expressions.sorted().joined(separator: ", ")),
        ]
    }
}

@MainActor @Observable final class CharacterCanonModel {
    enum Phase: Equatable { case idle, loading, review }

    enum Issue: Error, Equatable {
        case stale, unauthorized, busy, cancelled, unavailable, invalidProposal, failed(ProviderFailure)

        var message: String {
            switch self {
            case .stale: studioText("The project changed. Review the character proposal again.")
            case .unauthorized: studioText("This provider route is not enabled and qualified for character proposals.")
            case .busy: studioText("Another provider request is still active.")
            case .cancelled: studioText("Character proposal was cancelled. No character was added to canon.")
            case .unavailable: studioText("Character proposals are not available for this route.")
            case .invalidProposal:
                studioText("The character proposal does not match the shipped character choices, so nothing was added to canon.")
            case .failed(let failure):
                if case .invalidOutput = failure {
                    studioText("The provider returned values outside the shipped character choices. Nothing was added to canon.")
                } else {
                    failure.displayLabel
                }
            }
        }
    }

    struct Proposal: Identifiable, Sendable {
        let id: UUID
        let route: ProviderRoute
        let operation: ProviderOperation
        fileprivate let epoch: UUID
        fileprivate let baseRevisionID: UUID
    }

    struct ReviewState {
        let definition: CharacterDefinition
        let conflicts: [CanonConflict]
        fileprivate let canonical: SeriesStore.Review
    }

    private(set) var phase: Phase = .idle
    private(set) var pendingReview: ReviewState?
    private(set) var issue: Issue?
    @ObservationIgnored private var consentProposalID: UUID?
    @ObservationIgnored private var activeTicket: UUID?
    @ObservationIgnored private var runTask: Task<Void, Never>?

    var isRunning: Bool { phase == .loading }

    /// Prepares the shown approval without sending anything. Only `confirm` starts the one call.
    func prepare(route: ProviderRoute, in document: StudioDocument) -> Proposal? {
        issue = nil
        guard !isRunning else { issue = .busy; return nil }
        guard let head = document.head, SeriesStore.currentCanon(in: document) != nil else {
            issue = .stale
            return nil
        }
        guard let operation = CharacterPropose.operation(baseRevisionID: head.id, route: route) else {
            issue = .unavailable
            return nil
        }
        consentProposalID = operation.id
        return Proposal(id: operation.id, route: route, operation: operation,
                        epoch: document.editEpoch, baseRevisionID: head.id)
    }

    /// Declining or dismissing the approval sheet revokes the prepared operation; nothing is sent.
    func decline() { consentProposalID = nil }

    /// Called only from the affirmative approval button. Makes exactly one call and validates the reply
    /// against the shipped bounded choices before showing a review.
    @discardableResult
    func confirm(_ proposal: Proposal, in document: StudioDocument, client: CharacterProposeClient,
                 activity: ProviderActivity,
                 authorize: @escaping @MainActor (ProviderRoute) -> ProviderAuthorization?) -> Task<Void, Never>? {
        guard !isRunning, consentProposalID == proposal.id else { return nil }
        consentProposalID = nil
        guard document.editEpoch == proposal.epoch, document.head?.id == proposal.baseRevisionID else {
            issue = .stale
            return nil
        }
        guard let authorization = authorize(proposal.route), authorization.route == proposal.route else {
            issue = .unauthorized
            return nil
        }
        guard activity.claim(proposal.operation.id) else { issue = .busy; return nil }
        let ticket = proposal.id
        activeTicket = ticket
        phase = .loading
        issue = nil
        pendingReview = nil
        let consent = ProviderConsent(approving: proposal.operation)
        let job = Task { [self] in
            defer {
                activity.release(proposal.operation.id)
                if activeTicket == ticket {
                    activeTicket = nil
                    runTask = nil
                }
            }
            do {
                let result = await client.run(proposal.operation, consent, authorization) { _ in }
                try Task.checkCancellation()
                guard activeTicket == ticket else { return }
                let definition = try result.get()
                try validate(definition)
                guard document.editEpoch == proposal.epoch, document.head?.id == proposal.baseRevisionID else {
                    issue = .stale
                    phase = .idle
                    return
                }
                guard let current = SeriesStore.currentCanon(in: document) else {
                    issue = .stale
                    phase = .idle
                    return
                }
                let fact = CanonFact(id: UUID(), version: 1, status: .draft, value: .character(definition),
                                     source: "Character proposal")
                let review = try SeriesStore.review(CanonProposal(baseRevisionID: current.id, facts: [fact]), in: document)
                pendingReview = ReviewState(definition: definition, conflicts: review.conflicts, canonical: review)
                phase = .review
            } catch is CancellationError {
                if activeTicket == ticket { phase = .idle; issue = .cancelled }
            } catch let error as ProviderFailure {
                if activeTicket == ticket { phase = .idle; issue = .failed(error) }
            } catch {
                if activeTicket == ticket { phase = .idle; issue = .invalidProposal }
            }
        }
        runTask = job
        return job
    }

    private func validate(_ definition: CharacterDefinition) throws {
        try definition.validate()
        guard definition.base == CharacterBase.host.id else { throw Issue.invalidProposal }
    }

    /// Rejecting the reviewed proposal changes neither canon nor any episode.
    func reject() {
        guard !isRunning else { return }
        pendingReview = nil
        phase = .idle
        issue = nil
    }

    /// Separate user approval stores the proposed CharacterDefinition in the series bible (canon).
    func approve(confirming conflicts: Set<UUID>, in document: StudioDocument, undoManager: UndoManager) throws {
        guard let pendingReview else { throw Issue.invalidProposal }
        do {
            try SeriesStore.approve(pendingReview.canonical, confirming: conflicts, in: document, undoManager: undoManager)
            self.pendingReview = nil
            phase = .idle
            issue = nil
        } catch let error as CanonError {
            issue = error == .staleBase ? .stale : .invalidProposal
            throw error
        }
    }

    func cancel() {
        guard isRunning else { return }
        activeTicket = nil
        runTask?.cancel()
        runTask = nil
        phase = .idle
        issue = .cancelled
    }
}

struct CharacterCanonView: View {
    let document: StudioDocument
    let settings: StudioSettings
    let client: CharacterProposeClient
    @Environment(\.undoManager) private var undoManager
    @State private var model = CharacterCanonModel()
    @State private var route: ProviderRoute?
    @State private var approval: CharacterCanonModel.Proposal?

    init(document: StudioDocument, settings: StudioSettings,
         client: CharacterProposeClient = .installed()) {
        self.document = document
        self.settings = settings
        self.client = client
    }

    private var readyRoutes: [ProviderRoute] {
        settings.providers.routes.map(\.route).filter {
            $0.capability == .text && settings.providerAuthorization(for: $0) != nil
        }
    }

    var body: some View {
        Section(studioText("Characters")) {
            if readyRoutes.isEmpty {
                LabeledContent(studioText("Character provider"), value: studioText("No qualified route available"))
                Text(studioText("Review provider availability in Settings > Providers."))
            } else {
                Picker(studioText("Character provider"), selection: $route) {
                    Text(studioText("Not selected")).tag(nil as ProviderRoute?)
                    ForEach(readyRoutes, id: \.self) { route in
                        Text(route.provider.displayName).tag(Optional(route))
                    }
                }
                .disabled(model.isRunning)
                Button(studioText("Propose Character…")) {
                    guard let route, let prepared = model.prepare(route: route, in: document) else { return }
                    approval = prepared
                }
                .disabled(route == nil || undoManager == nil || model.isRunning || settings.providers.activity.busy)
                .accessibilityIdentifier("camstudio.character.propose")
            }
            Text(studioText("A character proposal makes one call to a text provider. Values come only from the shipped base character. Nothing is added to canon until you approve the proposal."))
                .foregroundStyle(.secondary)
            if model.isRunning {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(studioText("Proposing a character…")).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(studioText("Proposing a character…"))
                Button(studioText("Cancel Character Proposal"), role: .cancel) { model.cancel() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("camstudio.character.cancel")
            }
            if let issue = model.issue {
                Text(issue.message)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("camstudio.character.issue")
            }
        }
        .task { await settings.providers.refresh() }
        .sheet(item: $approval, onDismiss: { model.decline() }) { proposal in
            CharacterApprovalSheet(proposal: proposal, onApprove: { approved in
                _ = model.confirm(approved, in: document, client: client,
                                  activity: settings.providers.activity,
                                  authorize: settings.providerAuthorization)
                approval = nil
            }, onDecline: {
                approval = nil
                model.decline()
            })
        }
        .sheet(isPresented: Binding(get: { model.pendingReview != nil }, set: { presented in
            if !presented { model.reject() }
        })) {
            if let undoManager {
                CharacterReviewSheet(model: model, document: document, undoManager: undoManager)
            }
        }
    }
}

struct CharacterApprovalSheet: View {
    let proposal: CharacterCanonModel.Proposal
    let onApprove: (CharacterCanonModel.Proposal) -> Void
    let onDecline: () -> Void
    @State private var decided = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(studioText("Propose a character?"))
                .font(.title2)
                .accessibilityAddTraits(.isHeader)
            LabeledContent(studioText("Provider route"), value: routeLabel)
                .accessibilityIdentifier("camstudio.characterApproval.route")
            LabeledContent(studioText("Calls allowed"), value: studioText("One call"))
                .accessibilityIdentifier("camstudio.characterApproval.cap")
            Text(studioText("One characterPropose call. There are no follow-up calls."))
            Divider()
            Text(studioText("Data sent"))
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            ForEach(CharacterDisplay.baseChoices(), id: \.label) { row in
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.label).font(.subheadline.weight(.semibold))
                    Text(row.value).textSelection(.enabled)
                }
                .accessibilityElement(children: .combine)
            }
            Text(studioText("No images or attachments are sent."))
            DisclosureGroup(studioText("Exact text to send")) {
                ScrollView {
                    Text(verbatim: proposal.operation.prompt)
                        .font(.system(.body, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 160)
                .accessibilityLabel(studioText("Exact text to send"))
            }
            Text(studioText("Calls may use your included subscription quota; no paid credits or extra usage are authorized."))
            Text(studioText("Nothing is added to the series canon until you approve a proposed character."))
            HStack {
                Spacer()
                Button(studioText("Decline"), role: .cancel) { decline() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(decided)
                    .accessibilityLabel(studioText("Decline"))
                    .accessibilityIdentifier("camstudio.characterApproval.decline")
                Button(studioText("Approve One Character Call")) { approve() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(decided)
                    .accessibilityLabel(studioText("Approve One Character Call"))
                    .accessibilityIdentifier("camstudio.characterApproval.approve")
            }
        }
        .padding(20)
        .frame(minWidth: 480, idealWidth: 580)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(studioText("Character proposal approval"))
    }

    private var routeLabel: String {
        "\(proposal.route.provider.displayName) — \(proposal.route.capabilityLabel)"
    }

    private func approve() {
        guard !decided else { return }
        decided = true
        onApprove(proposal)
    }

    private func decline() {
        guard !decided else { return }
        decided = true
        onDecline()
    }
}

struct CharacterReviewSheet: View {
    @Bindable var model: CharacterCanonModel
    let document: StudioDocument
    let undoManager: UndoManager
    @Environment(\.dismiss) private var dismiss
    @State private var replaceConflicts = false

    @ViewBuilder var body: some View {
        if let pending = model.pendingReview {
            VStack(alignment: .leading, spacing: 12) {
                Text(studioText("Review Proposed Character"))
                    .font(.title2)
                    .accessibilityAddTraits(.isHeader)
                Text(studioText("Only approval adds this character to the series canon. Earlier episodes keep their original canon versions."))
                Form {
                    Section(studioText("Proposed character")) {
                        LabeledContent(studioText("Name"), value: pending.definition.name)
                        LabeledContent(studioText("Base character"), value: pending.definition.base)
                        LabeledContent(studioText("Proportions"), value: CharacterDisplay.proportionText(pending.definition))
                        LabeledContent(studioText("Palette"), value: CharacterDisplay.paletteText(pending.definition))
                        LabeledContent(studioText("Outfit"), value: CharacterDisplay.outfitText(pending.definition))
                        LabeledContent(studioText("Poses"), value: CharacterDisplay.poses(pending.definition).joined(separator: ", "))
                        LabeledContent(studioText("Expressions"), value: CharacterDisplay.expressions(pending.definition).joined(separator: ", "))
                    }
                    if !pending.conflicts.isEmpty {
                        Section(studioText("Conflicting approved values")) {
                            ForEach(pending.conflicts, id: \.accepted.id) { conflict in
                                if case let .character(approved) = conflict.accepted.value {
                                    LabeledContent(studioText("Approved"), value: CharacterDisplay.fullText(approved))
                                }
                                LabeledContent(studioText("Proposed"), value: CharacterDisplay.fullText(pending.definition))
                            }
                            Toggle(studioText("Replace this character for future episodes"), isOn: $replaceConflicts)
                                .accessibilityIdentifier("camstudio.characterReview.replace")
                        }
                    }
                }
                .formStyle(.grouped)
                .accessibilityIdentifier("camstudio.characterReview.values")
                if let issue = model.issue {
                    Text(issue.message)
                        .foregroundStyle(.red)
                        .accessibilityIdentifier("camstudio.characterReview.issue")
                }
                HStack {
                    Spacer()
                    Button(studioText("Reject Proposal"), role: .cancel) {
                        model.reject()
                    }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("camstudio.characterReview.reject")
                    Button(studioText("Approve Character")) { approve(pending) }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!pending.conflicts.isEmpty && !replaceConflicts)
                        .accessibilityIdentifier("camstudio.characterReview.approve")
                }
            }
            .padding(20)
            .frame(minWidth: 480, idealWidth: 580, minHeight: 380, idealHeight: 520)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(studioText("Character review approval"))
        }
    }

    private func approve(_ pending: CharacterCanonModel.ReviewState) {
        do {
            let accepted = replaceConflicts ? Set(pending.conflicts.map(\.accepted.id)) : []
            try model.approve(confirming: accepted, in: document, undoManager: undoManager)
            dismiss()
        } catch {
            // The model exposes the failure and leaves canon unchanged.
        }
    }
}
