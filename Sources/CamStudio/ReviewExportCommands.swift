import AVFoundation
import AVKit
import AppKit
import CamKit
import Foundation
import StudioCore
import StudioMedia
import SwiftUI

typealias ReviewExportOperation = @Sendable (
    Episode, EditionLanguage, [MediaAdmission.Admitted], [ProductFact], URL, String, ShotRenderer.Mode,
    [String: CharacterDefinition], @escaping @Sendable (ReviewExport.Progress) -> Void
) async throws -> ReviewExport.Result

struct ReviewExportRequest: Equatable, Sendable {
    let episode: Episode
    let edition: CutEdition
    let language: EditionLanguage
}

@MainActor @Observable final class ReviewExportController {
    enum Blocker: Equatable, Sendable {
        case noAcceptedCut
        case noEdition(EditionLanguage)
        case missingNarration(EditionLanguage)
        case unclearedNarration(EditionLanguage)
        case missingMix(EditionLanguage)
        case unclearedMix(EditionLanguage)
        case missingCaptions(EditionLanguage)
        case invalidCut
        case unclearedScenePhoto(scene: Int)
        case privatePreviewVoice

        var reason: String {
            switch self {
            case .noAcceptedCut:
                studioText("There is no accepted cut to preview or export yet.")
            case .noEdition(let language):
                String(format: studioText("This cut has no %@ edition yet."), language.editionName)
            case .missingNarration(let language):
                String(format: studioText("The %@ edition has no narration."), language.editionName)
            case .unclearedNarration(let language):
                String(format: studioText("The %@ edition uses narration without export rights."), language.editionName)
            case .missingMix(let language):
                String(format: studioText("The %@ edition has no final audio mix."), language.editionName)
            case .unclearedMix(let language):
                String(format: studioText("The %@ edition audio mix is not cleared for export."), language.editionName)
            case .missingCaptions(let language):
                String(format: studioText("The %@ edition has no captions."), language.editionName)
            case .invalidCut:
                studioText("This cut does not pass export validation.")
            case .unclearedScenePhoto(let scene):
                String(format: studioText("Scene %d uses a photo without export rights."), scene)
            case .privatePreviewVoice:
                studioText("System Voice is for private preview only and cannot be exported.")
            }
        }

        var recovery: String {
            switch self {
            case .noAcceptedCut:
                studioText("Accept or open a cut with shots and both language editions, then try again.")
            case .noEdition, .missingNarration, .missingMix, .missingCaptions:
                studioText("Complete the selected language edition with cleared narration, mix and captions.")
            case .unclearedNarration, .unclearedMix:
                studioText("Import or record rights-cleared audio for this edition, rebuild its mix, then try again.")
            case .invalidCut:
                studioText("Check the captions, narration timing and cleared assets, then try again.")
            case .unclearedScenePhoto:
                studioText("Clear the photo rights or replace the photo in this scene, then try again.")
            case .privatePreviewVoice:
                studioText("Switch Preview voice to Cleared narration before exporting.")
            }
        }
    }

    enum Readiness: Equatable, Sendable {
        case ready(ReviewExportRequest)
        case blocked(Blocker)
    }

    enum ExportStep: Equatable, Sendable {
        case preparing
        case rendering(frame: Int)
        case checking
        case publishing

        var label: String {
            switch self {
            case .preparing: studioText("Preparing the selected edition…")
            case .rendering: studioText("Rendering the selected edition…")
            case .checking: studioText("Checking the exported movie and captions…")
            case .publishing: studioText("Publishing the movie and captions…")
            }
        }
    }

    enum Issue: Error, Equatable, Sendable {
        case blocked(Blocker)
        case destinationExists(folderName: String, suggestion: String)
        case invalidDestination
        case corruptAssets
        case stalePreview
        case exportFailed

        var reason: String {
            switch self {
            case .blocked(let blocker): blocker.reason
            case .destinationExists(let folderName, _):
                String(format: studioText("A folder named “%@” already exists."), folderName)
            case .invalidDestination: studioText("Choose a local folder with a valid export name.")
            case .corruptAssets: studioText("The accepted project contains media that could not be verified.")
            case .stalePreview: studioText("The project changed while the preview was rendering.")
            case .exportFailed: studioText("The export did not complete. No existing files were replaced.")
            }
        }

        var recovery: String {
            switch self {
            case .blocked(let blocker): blocker.recovery
            case .destinationExists:
                studioText("Choose the suggested new name or another folder; nothing was overwritten.")
            case .invalidDestination:
                studioText("Choose a local folder and try again.")
            case .corruptAssets:
                studioText("Reopen the saved project and check its accepted media before exporting.")
            case .stalePreview:
                studioText("Preview the current accepted cut again.")
            case .exportFailed:
                studioText("Check free space and permissions, then export again.")
            }
        }
    }

    enum ExportStatus: Equatable {
        case idle
        case running(ExportStep)
        case cancelling
        case finished(folder: URL, movie: URL, captions: URL, frames: Int)
        case failed(Issue)
        case cancelled
    }

    enum PreviewStatus: Equatable {
        case idle
        case running(ExportStep)
        case cancelling
        case ready(movie: URL, captions: URL, folder: URL)
        case failed(Issue)
        case cancelled
    }

    private(set) var exportStatus: ExportStatus = .idle
    private(set) var previewStatus: PreviewStatus = .idle
    private(set) var previewCueText: String?
    private(set) var isSystemVoicePreview = false
    private(set) var player: AVPlayer?

    @ObservationIgnored private let exportOperation: ReviewExportOperation
    @ObservationIgnored private let activity: StudioActivity
    @ObservationIgnored private let systemVoice = SystemVoicePreview()
    @ObservationIgnored private var exportTask: Task<Void, Never>?
    @ObservationIgnored private var previewTask: Task<Void, Never>?
    @ObservationIgnored private var exportTicket: UUID?
    @ObservationIgnored private var previewTicket: UUID?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var previewCues: [CaptionCue] = []
    @ObservationIgnored private var previewFolder: URL?
    @ObservationIgnored private var lastDestination: (parent: URL, requestedName: String, language: EditionLanguage)?

    init(exportOperation: @escaping ReviewExportOperation = ReviewExportController.defaultExport,
         activity: StudioActivity = .shared) {
        self.exportOperation = exportOperation
        self.activity = activity
    }

    nonisolated static let defaultExport: ReviewExportOperation = {
        episode, language, assets, facts, parent, folderName, mode, characters, progress in
        try await ReviewExport.export(episode, language: language, assets: assets, approvedFacts: facts,
                                      to: parent, folderName: folderName, mode: mode,
                                      characters: characters, progress: progress)
    }

    var isExporting: Bool {
        switch exportStatus {
        case .running, .cancelling: true
        default: false
        }
    }

    var isPreviewing: Bool {
        switch previewStatus {
        case .running, .cancelling: true
        default: false
        }
    }

    var isBusy: Bool { isExporting || isPreviewing || isSystemVoicePreview }

    // MARK: Readiness

    func readiness(in document: StudioDocument, workspace: ReviewWorkspace) -> Readiness {
        if workspace.previewVoice == .privateSystemVoice { return .blocked(.privatePreviewVoice) }
        guard let episode = document.activeEpisode, !episode.shots.isEmpty else { return .blocked(.noAcceptedCut) }
        let issues = document.sceneShotIssues
        if let index = episode.shots.firstIndex(where: { issues[$0.id] == .unclearedScenePhoto }) {
            return .blocked(.unclearedScenePhoto(scene: index + 1))
        }
        guard episode.shots.allSatisfy({ issues[$0.id] == nil }) else { return .blocked(.invalidCut) }
        let canon = try? SeriesStore.pinnedCanon(in: document, for: episode)
        return Self.readiness(for: episode, language: workspace.language, assets: document.package.graph.assets,
                              media: document.package.media, approvedFacts: canon?.productFacts ?? [],
                              characters: canon?.characters ?? [:])
    }

    static func readiness(for episode: Episode, language: EditionLanguage, assets: [Asset],
                          media: [String: Data], approvedFacts: [ProductFact],
                          characters: [String: CharacterDefinition] = [:]) -> Readiness {
        guard let edition = episode.edition(language) else { return .blocked(.noEdition(language)) }
        guard let voice = edition.voice,
              let narration = assets.first(where: { $0.digest == voice.assetDigest && $0.kind == .narration }),
              media[voice.assetDigest] != nil else { return .blocked(.missingNarration(language)) }
        let matchingOrigin: Bool
        switch voice {
        case .recording:
            matchingOrigin = narration.provenance.origin == .userImport
        case .preset(let preset, _):
            matchingOrigin = narration.provenance.origin == .preset(engine: preset.engine, modelRevision: preset.modelRevision,
                                                                   preset: preset.preset)
        }
        guard narration.isExportable, matchingOrigin else { return .blocked(.unclearedNarration(language)) }
        guard let mixDigest = edition.mixAssetDigest,
              let mix = assets.first(where: { $0.digest == mixDigest && $0.kind == .mix }),
              media[mixDigest] != nil else { return .blocked(.missingMix(language)) }
        guard mix.isExportable else { return .blocked(.unclearedMix(language)) }
        guard !edition.captions.isEmpty else { return .blocked(.missingCaptions(language)) }
        do { _ = try ReviewExport.srt(for: edition) } catch { return .blocked(.invalidCut) }
        do {
            try episode.validatePlan(expectedBrief: episode.brief, approvedFacts: approvedFacts, assets: assets,
                                     characters: characters, requirePairedScriptLines: false)
        } catch { return .blocked(.invalidCut) }
        if let scene = episode.unclearedScenePhotoScene(approvedFacts: approvedFacts, assets: assets,
                                                         characters: characters) {
            return .blocked(.unclearedScenePhoto(scene: scene))
        }
        return .ready(ReviewExportRequest(episode: episode, edition: edition, language: language))
    }

    static func defaultFolderName(for language: EditionLanguage) -> String { "Review-\(language.rawValue)" }

    static func nextAvailableFolderName(base: String, in parent: URL) -> String {
        let fm = FileManager.default
        if !fm.fileExists(atPath: parent.appending(path: base, directoryHint: .isDirectory).path) { return base }
        for index in 2...9_999 {
            let candidate = "\(base)-\(index)"
            if !fm.fileExists(atPath: parent.appending(path: candidate, directoryHint: .isDirectory).path) {
                return candidate
            }
        }
        return "\(base)-\(UUID().uuidString.prefix(6))"
    }

    static func renderMode(for episode: Episode, assets: [Asset]) -> ShotRenderer.Mode {
        let byDigest = Dictionary(uniqueKeysWithValues: assets.map { ($0.digest, $0) })
        let illustrative = episode.shots.contains { shot in
            shot.visual.layers.contains { layer in
                guard case let .photo(photo) = layer, let asset = byDigest[photo.assetDigest] else { return false }
                if case .generated = asset.provenance.origin { return true }
                return false
            }
        }
        return illustrative ? .admittedVisuals : .photoAndNative
    }

    @concurrent static func admittedAssets(digests: Set<String>, assets: [Asset],
                                                   media: [String: Data]) async throws -> [MediaAdmission.Admitted] {
        try Task.checkCancellation()
        return try assets.filter { digests.contains($0.digest) }.map { asset in
            try Task.checkCancellation()
            guard let bytes = media[asset.digest] else { throw Issue.corruptAssets }
            do { return try MediaAdmission.admit(asset, bytes: bytes) }
            catch { throw Issue.corruptAssets }
        }
    }

    // MARK: Export

    @discardableResult
    func export(in document: StudioDocument, workspace: ReviewWorkspace, to parent: URL, folderName: String? = nil) -> Task<Void, Never>? {
        guard !isBusy, exportTask == nil else { return nil }
        let ready = readiness(in: document, workspace: workspace)
        guard case .ready(let request) = ready else {
            if case .blocked(let blocker) = ready { exportStatus = .failed(.blocked(blocker)) }
            return nil
        }
        guard parent.isFileURL else {
            exportStatus = .failed(.invalidDestination)
            return nil
        }
        let language = request.language
        let requestedName = folderName ?? Self.defaultFolderName(for: language)
        let final = parent.appending(path: requestedName, directoryHint: .isDirectory)
        if FileManager.default.fileExists(atPath: final.path) {
            exportStatus = .failed(.destinationExists(folderName: requestedName,
                                                      suggestion: Self.nextAvailableFolderName(base: requestedName, in: parent)))
            return nil
        }
        let episode = request.episode
        let canon = try? SeriesStore.pinnedCanon(in: document, for: episode)
        let facts = canon?.productFacts ?? []
        let characters = canon?.characters ?? [:]
        let digests = Set(episode.record(revisionID: UUID()).assetDigests)
        let graphAssets = document.package.graph.assets
        let media = document.package.media
        let mode = Self.renderMode(for: episode, assets: graphAssets)
        let operation = exportOperation
        let activity = self.activity
        let ticket = UUID()
        exportTicket = ticket
        lastDestination = (parent, requestedName, language)
        exportStatus = .running(.preparing)
        let lease = activity.begin(.rendering)
        let job = Task { [weak self] in
            defer {
                activity.end(.rendering, lease)
                if let self, self.exportTicket == ticket {
                    self.exportTask = nil
                    self.exportTicket = nil
                }
            }
            do {
                try Task.checkCancellation()
                let admitted = try await Self.admittedAssets(digests: digests, assets: graphAssets, media: media)
                try Task.checkCancellation()
                let progress: @Sendable (ReviewExport.Progress) -> Void = { [weak self] update in
                    Task { @MainActor [weak self] in self?.receiveExport(update, ticket: ticket) }
                }
                let result = try await operation(episode, language, admitted, facts, parent, requestedName, mode,
                                                  characters, progress)
                try Task.checkCancellation()
                guard let self, self.exportTicket == ticket else { return }
                self.exportStatus = .finished(folder: result.directory, movie: result.movie,
                                              captions: result.captions, frames: result.frameCount)
            } catch is CancellationError {
                if let self, self.exportTicket == ticket { self.exportStatus = .cancelled }
            } catch let error as Issue {
                if let self, self.exportTicket == ticket { self.exportStatus = .failed(error) }
            } catch let error as ReviewExport.Issue {
                if let self, self.exportTicket == ticket {
                    switch error {
                    case .destinationExists:
                        self.exportStatus = .failed(.destinationExists(
                            folderName: requestedName,
                            suggestion: Self.nextAvailableFolderName(base: requestedName, in: parent)))
                    case .invalidDestination:
                        self.exportStatus = .failed(.invalidDestination)
                    default:
                        self.exportStatus = .failed(.exportFailed)
                    }
                }
            } catch {
                if let self, self.exportTicket == ticket { self.exportStatus = .failed(.exportFailed) }
            }
        }
        exportTask = job
        return job
    }

    func chooseDestinationAndExport(in document: StudioDocument, workspace: ReviewWorkspace) {
        let panel = NSOpenPanel()
        panel.title = studioText("Choose export folder")
        panel.message = studioText("CamStudio publishes a new folder with the movie and captions. Existing files are never replaced.")
        panel.prompt = studioText("Export")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let parent = panel.url else { return }
        export(in: document, workspace: workspace, to: parent, folderName: nil)
    }

    func retryWithSuggestedFolder(in document: StudioDocument, workspace: ReviewWorkspace) {
        guard let last = lastDestination,
              case .failed(.destinationExists(_, let suggestion)) = exportStatus,
              suggestion.hasPrefix(last.requestedName + "-") else { return }
        export(in: document, workspace: workspace, to: last.parent, folderName: suggestion)
    }

    func cancelExport() {
        guard let task = exportTask else { return }
        exportStatus = .cancelling
        task.cancel()
    }

    private func receiveExport(_ progress: ReviewExport.Progress, ticket: UUID) {
        guard exportTicket == ticket else { return }
        if case .cancelling = exportStatus { return }
        switch progress {
        case .rendering(let frame): exportStatus = .running(.rendering(frame: frame))
        case .checking: exportStatus = .running(.checking)
        case .publishing: exportStatus = .running(.publishing)
        }
    }

    // MARK: Preview

    @discardableResult
    func preview(in document: StudioDocument, workspace: ReviewWorkspace) -> Task<Void, Never>? {
        guard !isBusy, previewTask == nil else { return nil }
        stopPlayback(removeFiles: true)
        let ready = readiness(in: document, workspace: workspace)
        guard case .ready(let request) = ready else {
            if case .blocked(let blocker) = ready { previewStatus = .failed(.blocked(blocker)) }
            return nil
        }
        let root = FileManager.default.temporaryDirectory.appending(path: "CamStudioPreview-\(UUID().uuidString)", directoryHint: .isDirectory)
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        } catch {
            previewStatus = .failed(.exportFailed)
            return nil
        }
        let episode = request.episode
        let language = request.language
        let headID = document.head?.id
        let epoch = document.editEpoch
        let canon = try? SeriesStore.pinnedCanon(in: document, for: episode)
        let facts = canon?.productFacts ?? []
        let characters = canon?.characters ?? [:]
        let digests = Set(episode.record(revisionID: UUID()).assetDigests)
        let graphAssets = document.package.graph.assets
        let media = document.package.media
        let mode = Self.renderMode(for: episode, assets: graphAssets)
        let operation = exportOperation
        let activity = self.activity
        let ticket = UUID()
        previewTicket = ticket
        previewFolder = root
        previewCues = request.edition.captions
        previewStatus = .running(.preparing)
        let lease = activity.begin(.rendering)
        let job = Task { [weak self] in
            defer {
                activity.end(.rendering, lease)
                if let self, self.previewTicket == ticket {
                    self.previewTask = nil
                    self.previewTicket = nil
                }
            }
            do {
                try Task.checkCancellation()
                let admitted = try await Self.admittedAssets(digests: digests, assets: graphAssets, media: media)
                try Task.checkCancellation()
                let progress: @Sendable (ReviewExport.Progress) -> Void = { [weak self] update in
                    Task { @MainActor [weak self] in self?.receivePreview(update, ticket: ticket) }
                }
                let result = try await operation(episode, language, admitted, facts, root,
                                                  "preview-\(language.rawValue)", mode, characters, progress)
                try Task.checkCancellation()
                guard let self, self.previewTicket == ticket else { return }
                guard document.editEpoch == epoch, document.head?.id == headID, document.activeEpisode?.id == episode.id else {
                    throw Issue.stalePreview
                }
                self.previewStatus = .ready(movie: result.movie, captions: result.captions, folder: result.directory)
                self.previewBasis = PreviewBasis(headID: headID, epoch: epoch)
                self.installPlayer(movie: result.movie)
            } catch is CancellationError {
                try? FileManager.default.removeItem(at: root)
                if let self, self.previewTicket == ticket {
                    self.previewFolder = nil
                    self.previewStatus = .cancelled
                }
            } catch let error as Issue {
                try? FileManager.default.removeItem(at: root)
                if let self, self.previewTicket == ticket {
                    self.previewFolder = nil
                    self.previewStatus = .failed(error)
                }
            } catch {
                try? FileManager.default.removeItem(at: root)
                if let self, self.previewTicket == ticket {
                    self.previewFolder = nil
                    self.previewStatus = .failed(.exportFailed)
                }
            }
        }
        previewTask = job
        return job
    }

    func cancelPreview() {
        guard let task = previewTask else { return }
        previewStatus = .cancelling
        task.cancel()
    }

    private func receivePreview(_ progress: ReviewExport.Progress, ticket: UUID) {
        guard previewTicket == ticket else { return }
        if case .cancelling = previewStatus { return }
        switch progress {
        case .rendering(let frame): previewStatus = .running(.rendering(frame: frame))
        case .checking: previewStatus = .running(.checking)
        case .publishing: previewStatus = .running(.publishing)
        }
    }

    private func installPlayer(movie: URL) {
        removeTimeObserver()
        player?.pause()
        let player = AVPlayer(url: movie)
        self.player = player
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.1, preferredTimescale: 600), queue: .main) { [weak self] time in
            Task { @MainActor [weak self] in self?.updateCue(seconds: time.seconds) }
        }
    }

    private func updateCue(seconds: Double) {
        guard seconds.isFinite else { return }
        let ms = Int((seconds * 1_000).rounded())
        previewCueText = previewCues.first { ms >= $0.range.startMilliseconds && ms < $0.range.endMilliseconds }?.text
    }

    private func removeTimeObserver() {
        if let observer = timeObserver {
            player?.removeTimeObserver(observer)
            timeObserver = nil
        }
    }

    func playSystemVoicePreview(in document: StudioDocument, workspace: ReviewWorkspace) {
        guard workspace.previewVoice == .privateSystemVoice, let episode = document.activeEpisode,
              let edition = episode.edition(workspace.language), !edition.script.isEmpty else { return }
        stopPlayback(removeFiles: true)
        let text = edition.script.map(\.text).joined(separator: " ")
        do {
            try systemVoice.play(text, language: workspace.language)
            isSystemVoicePreview = true
        } catch {
            previewStatus = .failed(.blocked(.missingNarration(workspace.language)))
        }
    }

    func stopSystemVoicePreview() {
        systemVoice.stop()
        isSystemVoicePreview = false
    }

    /// Stops playback and removes private preview files. Never touches accepted project media or exports.
    func stopPreview() {
        previewBasis = nil
        previewTask?.cancel()
        previewTask = nil
        previewTicket = nil
        stopPlayback(removeFiles: true)
        previewStatus = .idle
    }

    private struct PreviewBasis: Equatable { let headID: UUID?; let epoch: UUID }
    @ObservationIgnored private var previewBasis: PreviewBasis?

    /// Drops a ready preview built from an older accepted head or edit epoch (scoped edit applied or undone).
    func invalidateStalePreview(in document: StudioDocument) {
        guard let basis = previewBasis, basis != PreviewBasis(headID: document.head?.id, epoch: document.editEpoch) else { return }
        stopPreview()
    }

    private func stopPlayback(removeFiles: Bool) {
        systemVoice.stop()
        isSystemVoicePreview = false
        removeTimeObserver()
        player?.pause()
        player = nil
        previewCueText = nil
        if removeFiles, let folder = previewFolder {
            try? FileManager.default.removeItem(at: folder)
            previewFolder = nil
        }
    }

    func cancel() {
        cancelExport()
        cancelPreview()
        stopSystemVoicePreview()
    }
}

private extension EditionLanguage {
    var editionName: String {
        switch self {
        case .en: studioText("English")
        case .vi: studioText("Vietnamese")
        }
    }
}

// MARK: - Audio pack consent

@MainActor @Observable final class AudioPackConsent {
    enum Pack: String, Identifiable, Sendable {
        case music, voice
        var id: String { rawValue }
    }

    enum Issue: Error, Equatable, Sendable {
        case consentRequired, unqualifiedVoice, downloadFailed, installFailed

        var message: String {
            switch self {
            case .consentRequired: studioText("Review the pack source, size and terms before installing.")
            case .unqualifiedVoice: studioText("Voice pack is not qualified for this build.")
            case .downloadFailed: studioText("The pack download did not complete. Nothing was installed.")
            case .installFailed: studioText("The pack could not be verified or installed. Existing data was kept.")
            }
        }
    }

    struct PackOffer: Equatable, Sendable {
        let name: String
        let detail: String
        let sourceURLs: [URL]
        let totalBytes: Int
        let termsURLs: [URL]
        let installable: Bool
        let unavailableReason: String?

        var sizeLabel: String {
            ByteCountFormatter.string(fromByteCount: Int64(totalBytes), countStyle: .file)
        }
    }

    var pendingConsent: Pack?
    private(set) var issue: Issue?
    private(set) var installing: Pack?
    private(set) var installedMusic = false
    @ObservationIgnored private var packTask: Task<Void, Never>?

    static let musicOffer = PackOffer(
        name: MusicPack.name, detail: MusicPack.fileName, sourceURLs: [MusicPack.source],
        totalBytes: MusicPack.bytes, termsURLs: [MusicPack.terms], installable: true, unavailableReason: nil
    )

    static let voiceOffer: PackOffer = {
        let offer = VoicePack.offer
        let sources = Array(Set(offer.files.map(\.source))).sorted { $0.absoluteString < $1.absoluteString }
        let detail = String(format: studioText("Revision %@ · Presets: %@"),
                            String(offer.revision.prefix(12)), offer.presets.joined(separator: ", "))
        return PackOffer(name: VoicePack.engine, detail: detail, sourceURLs: sources, totalBytes: offer.totalBytes,
                         termsURLs: offer.terms, installable: VoicePack.runtimeQualified,
                         unavailableReason: VoicePack.runtimeQualified ? nil : studioText("Voice pack is not qualified for this build."))
    }()

    func offer(for pack: Pack) -> PackOffer { pack == .music ? Self.musicOffer : Self.voiceOffer }

    static func musicFolder() -> URL {
        URL.applicationSupportDirectory.appending(path: "CamStudio/Packs/Music", directoryHint: .isDirectory)
    }

    static func voiceFolder() -> URL {
        URL.applicationSupportDirectory.appending(path: "CamStudio/Packs/Voice", directoryHint: .isDirectory)
    }

    func checkInstalledMusic() async {
        let folder = Self.musicFolder()
        let check = Task.detached(priority: .utility) { (try? MusicPack.installed(in: folder)) != nil }
        let verified = await check.value
        if !Task.isCancelled, verified { installedMusic = true }
    }

    func beginConsent(for pack: Pack) throws {
        let offer = offer(for: pack)
        guard offer.installable else {
            let issue: Issue = pack == .voice ? .unqualifiedVoice : .installFailed
            self.issue = issue
            throw issue
        }
        issue = nil
        pendingConsent = pack
    }

    func cancelConsent() {
        pendingConsent = nil
    }

    /// Only an affirmative choice from the consent sheet reaches these methods. No download or file write happens before.
    func approveMusicInstall(in ownedFolder: URL) throws -> MusicPack.Approval {
        guard pendingConsent == .music else { throw Issue.consentRequired }
        pendingConsent = nil
        return MusicPack.approveInstall(in: ownedFolder)
    }

    func approveVoiceInstall(in ownedFolder: URL) throws -> VoicePack.Approval {
        guard pendingConsent == .voice else { throw Issue.consentRequired }
        pendingConsent = nil
        return try VoicePack.approveInstall(in: ownedFolder)
    }

    func startMusicInstall(in ownedFolder: URL = AudioPackConsent.musicFolder()) {
        guard installing == nil else { return }
        do {
            let approval = try approveMusicInstall(in: ownedFolder)
            installing = .music
            issue = nil
            packTask = Task { [weak self] in
                let scratch = FileManager.default.temporaryDirectory.appending(path: "CamStudioMusic-\(UUID().uuidString)", directoryHint: .isDirectory)
                defer {
                    try? FileManager.default.removeItem(at: scratch)
                    if let self { self.installing = nil; self.packTask = nil }
                }
                do {
                    try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
                    let configuration = URLSessionConfiguration.ephemeral
                    configuration.timeoutIntervalForRequest = 60
                    configuration.httpCookieStorage = nil
                    configuration.urlCredentialStorage = nil
                    let (download, response) = try await URLSession(configuration: configuration).download(from: MusicPack.source)
                    guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Issue.downloadFailed }
                    try Task.checkCancellation()
                    let staged = scratch.appending(path: MusicPack.fileName)
                    try FileManager.default.moveItem(at: download, to: staged)
                    try FileManager.default.createDirectory(at: ownedFolder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                    _ = try await approval.activate(stagedFile: staged)
                    try Task.checkCancellation()
                    self?.installedMusic = true
                } catch is CancellationError {
                    self?.issue = nil
                } catch let issue as Issue {
                    self?.issue = issue
                } catch {
                    self?.issue = .installFailed
                }
            }
        } catch {
            issue = error as? Issue ?? .consentRequired
        }
    }

    func cancelPackInstall() {
        packTask?.cancel()
        packTask = nil
        installing = nil
    }
}

// MARK: - Views

struct ReviewExportSection: View {
    let document: StudioDocument
    let workspace: ReviewWorkspace
    let exporter: ReviewExportController
    let session: ReviewSession

    private var readiness: ReviewExportController.Readiness {
        exporter.readiness(in: document, workspace: workspace)
    }

    var body: some View {
        Section(studioText("Preview & export")) {
            LabeledContent(studioText("Selected edition"), value: workspace.language == .en ? studioText("English") : studioText("Vietnamese"))
            switch readiness {
            case .blocked(let blocker):
                Text(blocker.reason).accessibilityIdentifier("camstudio.export.blocked")
                Text(blocker.recovery).font(.caption).foregroundStyle(.secondary)
            case .ready:
                Text(studioText("This edition is ready for local preview and export. System Voice preview never enters the project."))
                    .foregroundStyle(.secondary)
            }
            previewControls
            exportControls
        }
    }

    @ViewBuilder private var previewControls: some View {
        if workspace.previewVoice == .privateSystemVoice {
            HStack {
                Button(studioText("Play System Voice Preview")) {
                    exporter.playSystemVoicePreview(in: document, workspace: workspace)
                }
                .disabled(exporter.isExporting)
                if exporter.isSystemVoicePreview {
                    Button(studioText("Stop Preview"), action: exporter.stopSystemVoicePreview)
                }
            }
            Text(studioText("System Voice plays only through this private preview and is never packaged or exported."))
                .font(.caption).foregroundStyle(.secondary)
        } else {
            HStack {
                Button(studioText("Preview Edition")) {
                    exporter.preview(in: document, workspace: workspace)
                }
                .disabled(!isReady || exporter.isBusy || session.isRunning || session.isEditing)
                .accessibilityIdentifier("camstudio.export.preview")
                if exporter.isPreviewing {
                    Button(studioText("Cancel Preview"), action: exporter.cancelPreview)
                } else if case .ready = exporter.previewStatus {
                    Button(studioText("Stop Preview"), action: exporter.stopPreview)
                }
            }
        }
        switch exporter.previewStatus {
        case .idle, .cancelled:
            EmptyView()
        case .running(let step):
            ProgressView(step.label)
        case .cancelling:
            ProgressView(studioText("Cancelling and removing the incomplete preview…"))
        case .ready(let movie, let captions, _):
            if let player = exporter.player {
                VideoPlayer(player: player)
                    .aspectRatio(9.0 / 16.0, contentMode: .fit)
                    .frame(maxWidth: 260, minHeight: 220, maxHeight: 360)
                    .accessibilityLabel(studioText("Portrait review preview"))
            }
            if let cue = exporter.previewCueText {
                Text(cue).font(.headline).accessibilityIdentifier("camstudio.export.caption")
            }
            Text(studioText("Preview uses a temporary file outside the project; only Export publishes a movie and captions."))
                .font(.caption).foregroundStyle(.secondary)
            Text(verbatim: "\(movie.lastPathComponent) · \(captions.lastPathComponent)")
                .font(.caption2).foregroundStyle(.secondary)
        case .failed(let issue):
            Text(issue.reason).accessibilityIdentifier("camstudio.export.previewIssue")
            Text(issue.recovery).font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var exportControls: some View {
        HStack {
            Button(studioText("Export Edition…")) {
                exporter.chooseDestinationAndExport(in: document, workspace: workspace)
            }
            .disabled(!isReady || exporter.isBusy || session.isRunning || session.isEditing)
            .accessibilityIdentifier("camstudio.export.export")
            if exporter.isExporting {
                Button(studioText("Cancel Export"), action: exporter.cancelExport)
            }
        }
        switch exporter.exportStatus {
        case .idle, .cancelled:
            EmptyView()
        case .running(let step):
            ProgressView(exportProgressLabel(step))
        case .cancelling:
            ProgressView(studioText("Cancelling and removing the incomplete export…"))
        case .finished(let folder, let movie, let captions, let frames):
            Text(String(format: studioText("Exported %lld frames to %@."), frames, folder.lastPathComponent))
                .accessibilityIdentifier("camstudio.export.finished")
            Text(verbatim: "\(movie.lastPathComponent) · \(captions.lastPathComponent)")
                .font(.caption).foregroundStyle(.secondary)
            Button(studioText("Show in Finder")) {
                NSWorkspace.shared.activateFileViewerSelecting([movie, captions])
            }
        case .failed(let issue):
            Text(issue.reason).accessibilityIdentifier("camstudio.export.issue")
            Text(issue.recovery).font(.caption).foregroundStyle(.secondary)
            if case .destinationExists(_, let suggestion) = issue {
                Button(String(format: studioText("Export as “%@”"), suggestion)) {
                    exporter.retryWithSuggestedFolder(in: document, workspace: workspace)
                }
                .disabled(exporter.isBusy)
            }
        }
    }

    private var isReady: Bool {
        if case .ready = readiness { return true }
        return false
    }

    private func exportProgressLabel(_ step: ReviewExportController.ExportStep) -> String {
        switch step {
        case .rendering(let frame):
            String(format: studioText("Rendering frame %lld of 900…"), frame)
        default:
            step.label
        }
    }
}

enum AudioPackAccessibility {
    struct Control: Equatable {
        let identifier: String
        let label: String
    }

    static func termsLink(for pack: AudioPackConsent.Pack, index: Int) -> Control {
        Control(identifier: "camstudio.packs.\(pack.rawValue).terms.\(index)",
                label: studioText("Pack terms and license"))
    }

    static func installButton(for pack: AudioPackConsent.Pack) -> Control {
        Control(identifier: "camstudio.packs.\(pack.rawValue).install",
                label: pack == .music ? studioText("Install Music Pack…") : studioText("Install Voice Pack…"))
    }
}

struct AudioPackConsentSection: View {
    @Bindable var packs: AudioPackConsent

    var body: some View {
        Section(studioText("Narration & music packs")) {
            packRow(.music, offer: AudioPackConsent.musicOffer)
            Divider()
            packRow(.voice, offer: AudioPackConsent.voiceOffer)
            if let issue = packs.issue {
                Text(issue.message).accessibilityIdentifier("camstudio.packs.issue")
            }
            if let installing = packs.installing {
                HStack {
                    ProgressView(installing == .music ? studioText("Downloading and verifying the music pack…") : studioText("Installing the voice pack…"))
                    Button(studioText("Cancel Pack Install"), action: packs.cancelPackInstall)
                }
            }
            if packs.installedMusic {
                Text(studioText("Music pack installed and verified.")).accessibilityIdentifier("camstudio.packs.installed")
            }
        }
        .task { await packs.checkInstalledMusic() }
        .sheet(item: $packs.pendingConsent) { pack in
            consentSheet(pack)
        }
    }

    private func packRow(_ pack: AudioPackConsent.Pack, offer: AudioPackConsent.PackOffer) -> some View {
        let install = AudioPackAccessibility.installButton(for: pack)
        return VStack(alignment: .leading, spacing: 4) {
            LabeledContent(pack == .music ? studioText("Music pack") : studioText("Preset voice pack"), value: offer.name)
            Text(offer.detail).font(.caption).foregroundStyle(.secondary)
            Text(String(format: studioText("Pack size: %@"), offer.sizeLabel))
            ForEach(Array(offer.termsURLs.enumerated()), id: \.offset) { index, url in
                let terms = AudioPackAccessibility.termsLink(for: pack, index: index)
                Link(terms.label, destination: url)
                    .accessibilityLabel(terms.label)
                    .accessibilityIdentifier(terms.identifier)
            }
            if let reason = offer.unavailableReason {
                Text(reason).font(.caption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("camstudio.packs.unavailable")
            }
            Button(install.label) {
                do { try packs.beginConsent(for: pack) } catch {}
            }
            .accessibilityLabel(install.label)
            .accessibilityIdentifier(install.identifier)
            .disabled(!offer.installable || packs.installing != nil)
        }
    }

    private func consentSheet(_ pack: AudioPackConsent.Pack) -> some View {
        let offer = packs.offer(for: pack)
        return VStack(alignment: .leading, spacing: 12) {
            Text(String(format: studioText("Install %@?"), offer.name))
                .font(.title2).accessibilityAddTraits(.isHeader)
            Text(studioText("Review the exact pack source, size and terms before downloading. CamStudio verifies the pinned bytes before activating them."))
            Form {
                LabeledContent(studioText("Pack"), value: offer.name)
                LabeledContent(studioText("Details"), value: offer.detail)
                LabeledContent(studioText("Pack size"), value: offer.sizeLabel)
                Section(studioText("Sources")) {
                    ForEach(offer.sourceURLs, id: \.self) { url in
                        Text(url.absoluteString).font(.caption).textSelection(.enabled)
                    }
                }
                Section(studioText("Terms")) {
                    ForEach(offer.termsURLs, id: \.self) { url in
                        Link(studioText("Pack terms and license"), destination: url)
                    }
                }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button(studioText("Cancel")) { packs.cancelConsent() }
                    .keyboardShortcut(.cancelAction)
                if pack == .music {
                    Button(studioText("Confirm and Download Music Pack")) {
                        packs.startMusicInstall()
                    }
                    .buttonStyle(.borderedProminent)
                } else {
                    Button(studioText("Confirm and Install Voice Pack")) {
                        do { _ = try packs.approveVoiceInstall(in: AudioPackConsent.voiceFolder()) } catch {}
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!offer.installable)
                }
            }
        }
        .padding(20)
        .frame(minWidth: 460, idealWidth: 560, minHeight: 420, idealHeight: 520)
    }
}
