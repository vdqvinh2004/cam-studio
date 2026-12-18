import StudioCore
import StudioMedia
import SwiftUI

/// Local scoped edit: pick a scene and grade, see what will be re-rendered, then confirm.
struct PromptEditView: View {
    let document: StudioDocument
    let session: ReviewSession
    @Environment(\.undoManager) private var undoManager
    @State private var shotID: UUID?
    @State private var grade: ShotGrade = .neutral
    @State private var proposal: ReviewSession.EditProposal?

    private var shots: [Shot] { document.activeEpisode?.shots ?? [] }
    private var selected: Shot? { shots.first { $0.id == shotID } ?? shots.first }

    static var narratorTitle: String { studioText("Change Narrator…") }

    static var narratorUnavailableReason: String? {
        VoicePack.runtimeQualified ? nil : AudioPackConsent.Issue.unqualifiedVoice.message
    }

    var body: some View {
        Section(studioText("Scene edit")) {
            Picker(studioText("Scene"), selection: Binding(get: { selected?.id }, set: { shotID = $0; grade = selected?.visual.grade ?? .neutral })) {
                ForEach(Array(shots.enumerated()), id: \.element.id) { index, shot in
                    Text(String(format: studioText("Scene %d"), index + 1)).tag(Optional(shot.id))
                }
            }
            Picker(studioText("Grade"), selection: $grade) {
                Text(studioText("Neutral")).tag(ShotGrade.neutral)
                Text(studioText("Darker")).tag(ShotGrade.darker)
                Text(studioText("Brighter")).tag(ShotGrade.brighter)
            }
            .onChange(of: selected?.id, initial: true) { grade = selected?.visual.grade ?? .neutral }
            Button(studioText("Preview Change…")) {
                guard let id = selected?.id else { return }
                do { proposal = try session.prepareEdit(.gradeScene(shotID: id, grade: grade), in: document) }
                catch { proposal = nil; session.dismissEdit() }
            }
            .disabled(selected == nil || undoManager == nil || session.isRunning || session.isEditing || selected?.visual.grade == grade)
            if let reason = Self.narratorUnavailableReason {
                // shortcut: display-only until a qualified replacement can supply narration and measured timing.
                Button(Self.narratorTitle) { }
                    .disabled(true)
                    .accessibilityHint(reason)
                Text(reason).foregroundStyle(.secondary)
            }
            if session.isEditing { ProgressView(studioText("Re-rendering the scene…")) }
            if let message = statusMessage { Text(message).foregroundStyle(.secondary) }
        }
        .confirmationDialog(studioText("Apply this change?"), isPresented: Binding(get: { proposal != nil }, set: { if !$0 { cancelProposal() } }),
                            presenting: proposal) { request in
            Button(studioText("Apply Change")) {
                if let undoManager { session.confirmEdit(request, in: document, undo: undoManager) }
                proposal = nil
            }
            Button(studioText("Cancel"), role: .cancel) { cancelProposal() }
        } message: { request in
            Text(String(format: studioText("Re-renders %d item and keeps %d others unchanged. You can undo this."),
                        request.scope.affectedIDs.count, request.scope.preservedIDs.count))
        }
    }

    private var statusMessage: String? {
        switch session.editStatus {
        case .idle, .rendering: nil
        case .accepted: studioText("Change applied. Choose Undo to revert it.")
        case .stale: studioText("The project changed. Preview the change again.")
        case .failed: studioText("Couldn’t apply this change. The project is unchanged.")
        }
    }

    private func cancelProposal() {
        proposal = nil
        session.dismissEdit()
    }
}
