import SwiftUI
import StudioCore
import StudioProviders
import UniformTypeIdentifiers

enum BriefAccessibility {
    static var productNameLabel: String { studioText("Product name") }
    static var promptLabel: String { studioText("What should the review cover?") }
}

struct ReviewView: View {
    let document: StudioDocument
    let settings: StudioSettings
    @Environment(\.undoManager) private var undoManager
    @State private var workspace = ReviewWorkspace()
    @State private var session = ReviewSession()
    @State private var exporter = ReviewExportController()
    @State private var packs = AudioPackConsent()
    @State private var choosingPhotos = false
    @State private var confirmingRights = false
    @State private var issue: ReviewWorkspace.Issue?

    private var cut: Episode? { document.activeEpisode }
    private var hasCut: Bool { cut?.shots.isEmpty == false }

    var body: some View {
        Form {
            if document.package.graph.project.episodeIDs.count > 1 { episodePicker }
            briefSection
            visualsSection
            cutSection
            if hasCut { PromptEditView(document: document, session: session) }
            ReviewExportSection(document: document, workspace: workspace, exporter: exporter, session: session)
            AudioPackConsentSection(packs: packs)
            if cut != nil { SeriesView(document: document, settings: settings) }
        }
        .formStyle(.grouped)
        .frame(minWidth: 500, minHeight: 480)
        .onChange(of: document.head?.id, initial: true) { workspace.loadBrief(from: document) }
        .onChange(of: cut?.id) {
            session.cancel()
            exporter.stopPreview()
            workspace.resetPhotoSelection()
            workspace.loadBrief(from: document)
        }
        .onChange(of: document.head?.id) { exporter.invalidateStalePreview(in: document) }
        .onChange(of: document.editEpoch) { exporter.invalidateStalePreview(in: document) }
        .onChange(of: workspace.language) { exporter.stopPreview() }
        .onChange(of: workspace.previewVoice) { exporter.stopPreview() }
        .onDisappear {
            workspace.cancelPhotoImport()
            session.cancel()
            exporter.cancel()
            exporter.stopPreview()
            packs.cancelPackInstall()
        }
        .fileImporter(isPresented: $choosingPhotos, allowedContentTypes: [.png, .jpeg], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                guard !urls.isEmpty else { return }
                workspace.stagePhotoSelection(urls)
                confirmingRights = true
            case .failure: workspace.finishPhotoImport(workspace.beginPhotoImport(), outcome: .failed)
            }
        }
        .alert(studioText("Confirm photo rights"), isPresented: $confirmingRights) {
            Button(studioText("Cancel"), role: .cancel) { _ = workspace.takeClearedPhotoSelection(confirmed: false) }
            Button(studioText("I have permission"), action: workspace.importClearedPhotos)
        } message: {
            Text(studioText("Import only photos you have permission to use in this review. These photos stay on your Mac."))
        }
        .focusedSceneValue(\.reviewContext, ReviewCommandContext(document: document, workspace: workspace, session: session, exporter: exporter))
    }

    private var episodePicker: some View {
        let ids = document.package.graph.project.episodeIDs
        return Picker(studioText("Episode"), selection: Binding(get: { cut?.id }, set: { id in
            if let id { document.selectEpisode(id) }
        })) {
            ForEach(ids, id: \.self) { id in
                Text(studioText(id == ids.first ? "Episode one" : "Episode two")).tag(Optional(id))
            }
        }
    }

    private var briefSection: some View {
        @Bindable var workspace = workspace
        return Section(studioText("Product brief")) {
            TextField(BriefAccessibility.productNameLabel, text: $workspace.productName)
                .accessibilityLabel(BriefAccessibility.productNameLabel)
                .accessibilityIdentifier("camstudio.brief.productName")
                .disabled(hasCut || cut.flatMap { try? SeriesStore.pinnedCanon(in: document, for: $0)?.productName } != nil)
            TextField(BriefAccessibility.promptLabel, text: $workspace.prompt, axis: .vertical)
                .lineLimit(3...7)
                .accessibilityLabel(BriefAccessibility.promptLabel)
                .accessibilityIdentifier("camstudio.brief.prompt")
                .disabled(hasCut)
            if !hasCut {
                Button(studioText("Accept Brief")) {
                    guard let undoManager else { return }
                    do { try workspace.saveBrief(in: document, undoManager: undoManager); issue = nil }
                    catch { issue = error as? ReviewWorkspace.Issue ?? .invalidBrief }
                }
                .disabled(undoManager == nil || workspace.isImporting || workspace.productName.isEmpty || workspace.prompt.isEmpty)
            }
            if issue != nil {
                Text(studioText("Enter a product name and a brief within the size limit."))
                    .accessibilityIdentifier("camstudio.brief.issue")
            }
        }
    }

    private var visualsSection: some View {
        @Bindable var workspace = workspace
        return Section(studioText("Visuals & planning")) {
            Picker(studioText("Visual source"), selection: $workspace.visuals) {
                Text(studioText("Not selected")).tag(nil as ReviewWorkspace.Visuals?)
                Text(studioText("Photos and native graphics")).tag(ReviewWorkspace.Visuals.photosAndGraphics)
                if settings.providers.canUse(ProviderRoute(provider: .codex, capability: .still)!, termsRead: !settings.showsTermsNotice) {
                    Text(studioText("Codex illustrative stills")).tag(ReviewWorkspace.Visuals.codex)
                } else {
                    Text(studioText("Codex stills — unavailable")).tag(ReviewWorkspace.Visuals.codex).disabled(true)
                }
            }
            .disabled(session.isRunning)
            if workspace.visuals == .photosAndGraphics {
                Button(studioText("Import Cleared Photos…")) { choosingPhotos = true }
                    .disabled(hasCut || workspace.isImporting)
            }
            if workspace.isImporting {
                ProgressView(studioText("Checking selected photos…"))
                Button(studioText("Cancel Import"), action: workspace.cancelPhotoImport)
            }
            if workspace.photoIssue != nil {
                Text(studioText("Couldn’t import these photos. Choose up to eight supported PNG or JPEG files within the size limit."))
            }
            if !workspace.imported.isEmpty {
                Text(studioText("Photos are staged. Accept the brief to keep them in this project."))
            }
            ReviewProviderControls(document: document, settings: settings, session: session, visuals: workspace.visuals)
        }
    }

    private var cutSection: some View {
        @Bindable var workspace = workspace
        return Section(studioText("Review cut")) {
            Picker(studioText("Narration and captions"), selection: $workspace.language) {
                Text(verbatim: "English").tag(EditionLanguage.en)
                Text(verbatim: "Tiếng Việt").tag(EditionLanguage.vi)
            }
            Picker(studioText("Preview voice"), selection: $workspace.previewVoice) {
                Text(studioText("Cleared narration")).tag(ReviewWorkspace.PreviewVoice.cleared)
                Text(studioText("System Voice — private preview only")).tag(ReviewWorkspace.PreviewVoice.privateSystemVoice)
            }
            if let cut, !cut.shots.isEmpty {
                LabeledContent(studioText("Shots"), value: cut.shots.count.formatted())
                if let edition = cut.edition(workspace.language) {
                    ForEach(edition.captions, id: \.lineID) { cue in Text(verbatim: cue.text) }
                }
            } else {
                Text(studioText("No accepted cut yet."))
                    .foregroundStyle(.secondary)
            }
            if workspace.exportRequest(in: document) == nil {
                Text(studioText("Export needs an accepted cut with cleared narration, mix and captions in the selected language."))
            }
        }
    }

}

@MainActor struct ReviewCommandContext {
    let document: StudioDocument
    let workspace: ReviewWorkspace
    let session: ReviewSession
    let exporter: ReviewExportController
}

extension FocusedValues {
    @Entry var reviewContext: ReviewCommandContext?
}

struct ReviewCommands: Commands {
    @FocusedValue(\.reviewContext) private var reviewContext

    var body: some Commands {
        CommandGroup(after: .saveItem) {
            Button(studioText("Export Edition…")) {
                guard let reviewContext else { return }
                reviewContext.exporter.chooseDestinationAndExport(in: reviewContext.document, workspace: reviewContext.workspace)
            }
            .disabled(!canExport)
            .help(exportHelp)
            if let reviewContext, reviewContext.exporter.isExporting {
                Button(studioText("Cancel Export")) { reviewContext.exporter.cancelExport() }
            }
            if let reviewContext, reviewContext.session.isRunning {
                Button(studioText("Cancel Provider Request")) { reviewContext.session.cancel() }
                    .disabled(reviewContext.session.status == .cancelling)
            }
            if let reviewContext, reviewContext.workspace.isImporting {
                Button(studioText("Cancel Import")) { reviewContext.workspace.cancelPhotoImport() }
            }
        }
    }

    private var canExport: Bool {
        guard let reviewContext, !reviewContext.exporter.isBusy, !reviewContext.session.isRunning,
              !reviewContext.session.isEditing, !reviewContext.workspace.isImporting else { return false }
        if case .ready = reviewContext.exporter.readiness(in: reviewContext.document, workspace: reviewContext.workspace) {
            return true
        }
        return false
    }

    private var exportHelp: String {
        guard let reviewContext else { return studioText("Focus a project window to export its accepted cut.") }
        return switch reviewContext.exporter.readiness(in: reviewContext.document, workspace: reviewContext.workspace) {
        case .ready:
            studioText("Publish the selected language edition as a new folder with a movie and captions.")
        case .blocked(let blocker):
            blocker.reason
        }
    }
}