import CamKit
import StudioCore
import SwiftUI

struct SeriesView: View {
    let document: StudioDocument
    let settings: StudioSettings
    @Environment(\.undoManager) private var undoManager
    @State private var nextBrief = ""
    @State private var pending: SeriesStore.Review?
    @State private var reviewing = false
    @State private var replaceConflicts = false
    @State private var issue: String?

    private var approved: [CanonFact] {
        SeriesStore.currentCanon(in: document)?.facts.filter { $0.status == .approved } ?? []
    }
    private var canStart: Bool {
        document.package.graph.project.episodeIDs.count == 1 && approved.contains { fact in
            if case .productIdentity = fact.value { return true }
            return false
        }
    }

    var body: some View {
        Group {
            Section(studioText("Series canon")) {
            if approved.isEmpty {
                Text(studioText("No canon has been approved. Saving an episode does not approve its facts."))
            } else {
                ForEach(approved, id: \.id) { fact in
                    Text(canonDescription(fact.value))
                }
            }
            Button(studioText("Review Canon from This Episode…")) {
                do {
                    pending = try SeriesStore.reviewActiveEpisode(in: document)
                    replaceConflicts = false
                    issue = nil
                    reviewing = true
                } catch {
                    issue = studioText("The episode has no valid canon proposal to review.")
                }
            }
            .disabled(undoManager == nil)
            if canStart {
                Text(studioText("Episode two uses the approved canon. Episode one keeps its original facts and media."))
                TextField(studioText("Episode two brief"), text: $nextBrief, axis: .vertical)
                    .lineLimit(2...5)
                Button(studioText("Start Episode Two")) {
                    guard let undoManager else { return }
                    do {
                        try SeriesStore.startEpisodeTwo(brief: nextBrief, in: document, undoManager: undoManager)
                        nextBrief = ""
                        issue = nil
                    } catch {
                        issue = studioText("Couldn’t start episode two. Check the brief and approved canon.")
                    }
                }
                .disabled(undoManager == nil || nextBrief.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
                if let issue {
                    Text(issue).accessibilityIdentifier("camstudio.series.issue")
                }
            }
            CharacterCanonView(document: document, settings: settings)
        }
        .sheet(isPresented: $reviewing, onDismiss: { pending = nil }) {
            if let pending { reviewSheet(pending) }
        }
    }

    private func reviewSheet(_ review: SeriesStore.Review) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(studioText("Review Series Canon")).font(.title2).accessibilityAddTraits(.isHeader)
            Text(studioText("Only approval updates canon for future episodes. Earlier episodes keep their original versions."))
            Form {
                Section(studioText("Proposed facts")) {
                    ForEach(review.proposal.facts, id: \.id) { fact in
                        Text(canonDescription(fact.value))
                    }
                }
                if !review.conflicts.isEmpty {
                    Section(studioText("Conflicting facts")) {
                        ForEach(review.conflicts, id: \.accepted.id) { conflict in
                            LabeledContent(studioText("Approved"), value: canonDescription(conflict.accepted.value))
                            LabeledContent(studioText("Proposed"), value: canonDescription(conflict.proposed.value))
                        }
                        Toggle(studioText("Replace these conflicting facts for future episodes"), isOn: $replaceConflicts)
                    }
                }
            }
            .formStyle(.grouped)
            if let issue { Text(issue) }
            HStack {
                Spacer()
                Button(studioText("Reject Proposal"), role: .cancel) { reviewing = false; issue = nil }
                    .keyboardShortcut(.cancelAction)
                Button(studioText("Approve Canon")) {
                    guard let undoManager else { return }
                    do {
                        let accepted = replaceConflicts ? Set(review.conflicts.map(\.accepted.id)) : []
                        try SeriesStore.approve(review, confirming: accepted, in: document, undoManager: undoManager)
                        reviewing = false
                        issue = nil
                    } catch CanonError.staleBase {
                        issue = studioText("The project changed. Reject this proposal and review it again.")
                    } catch {
                        issue = studioText("No canon update was accepted. Check the proposed facts and conflicts.")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(undoManager == nil || (!review.conflicts.isEmpty && !replaceConflicts))
            }
        }
        .padding(20)
        .frame(minWidth: 460, idealWidth: 540, minHeight: 360, idealHeight: 480)
    }

    private func canonDescription(_ value: CanonValue) -> String {
        switch value {
        case .productIdentity(let name): String(format: studioText("Product: %@"), name)
        case .productClaim(_, let text): String(format: studioText("Product claim: %@"), text[CamLanguage.isVietnamese ? .vi : .en])
        case .visualReference(let digest): String(format: studioText("Reference photo: %@"), String(digest.prefix(12)))
        case .palette(.neutral): studioText("Palette: neutral")
        case .palette(.warm): studioText("Palette: warm")
        case .palette(.cool): studioText("Palette: cool")
        case .narrator(let language, .recording(let digest)):
            String(format: studioText("%@ recording: %@"), language == .en ? "English" : "Tiếng Việt", String(digest.prefix(12)))
        case .narrator(let language, .preset(let voice, _)):
            String(format: studioText("%@ preset voice: %@"), language == .en ? "English" : "Tiếng Việt", voice.preset)
        case .character(let definition): CharacterDisplay.fullText(definition)
        }
    }
}