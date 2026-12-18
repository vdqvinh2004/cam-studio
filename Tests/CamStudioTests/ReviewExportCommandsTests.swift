import CamKit
import Foundation
import StudioCore
import StudioMedia
import Testing
import UniformTypeIdentifiers
@testable import CamStudio

@Suite @MainActor struct ReviewExportCommandsTests {
    @Test func readinessNamesMissingUnclearedAndPreviewOnlyNarrationWithRecovery() throws {
        let package = try exportFixturePackage()
        let episode = try #require(package.episodes.values.first)
        let assets = package.graph.assets
        let media = package.media
        let facts = episode.brief.facts
        guard case .ready(let ready) = ReviewExportController.readiness(
            for: episode, language: .en, assets: assets, media: media, approvedFacts: facts
        ) else { return #expect(Bool(false), "expected ready edition") }
        #expect(ready.language == .en)
        #expect(ready.edition.language == .en)

        let noMedia = ReviewExportController.readiness(
            for: episode, language: .en, assets: assets, media: [:], approvedFacts: facts)
        #expect(noMedia == .blocked(.missingNarration(.en)))

        let narrationDigest = try #require(episode.edition(.en)?.voice?.assetDigest)
        let unknownAssets = assets.map { asset in
            asset.digest == narrationDigest
                ? Asset(digest: asset.digest, kind: asset.kind, format: asset.format,
                        provenance: asset.provenance, exportUse: .unknown)
                : asset
        }
        let uncleared = ReviewExportController.readiness(
            for: episode, language: .en, assets: unknownAssets, media: media, approvedFacts: facts)
        #expect(uncleared == .blocked(.unclearedNarration(.en)))
        #expect(!(uncleared.blockerReason.isEmpty) && !(uncleared.blockerRecovery.isEmpty))

        var noMix = episode
        var editions = episode.editions
        let enIndex = try #require(editions.firstIndex { $0.language == .en })
        editions[enIndex] = CutEdition(language: .en, script: editions[enIndex].script, voice: editions[enIndex].voice,
                                       captions: editions[enIndex].captions, mixAssetDigest: nil)
        noMix = Episode(id: episode.id, brief: episode.brief, canonRevisionID: episode.canonRevisionID,
                        shots: episode.shots, editions: editions)
        #expect(ReviewExportController.readiness(for: noMix, language: .en, assets: assets, media: media,
                                                 approvedFacts: facts) == .blocked(.missingMix(.en)))

        editions[enIndex] = CutEdition(language: .en, script: editions[enIndex].script, voice: editions[enIndex].voice,
                                       captions: [], mixAssetDigest: episode.edition(.en)?.mixAssetDigest)
        let noCaptions = Episode(id: episode.id, brief: episode.brief, canonRevisionID: episode.canonRevisionID,
                                 shots: episode.shots, editions: editions)
        #expect(ReviewExportController.readiness(for: noCaptions, language: .en, assets: assets, media: media,
                                                 approvedFacts: facts) == .blocked(.missingCaptions(.en)))

        let enOnly = Episode(id: episode.id, brief: episode.brief, canonRevisionID: episode.canonRevisionID,
                             shots: episode.shots, editions: [episode.edition(.en)!])
        #expect(ReviewExportController.readiness(for: enOnly, language: .vi, assets: assets, media: media,
                                                 approvedFacts: facts) == .blocked(.noEdition(.vi)))

        let gapShots = Array(episode.shots.dropLast())
        let invalid = Episode(id: episode.id, brief: episode.brief, canonRevisionID: episode.canonRevisionID,
                              shots: gapShots, editions: episode.editions)
        let invalidResult = ReviewExportController.readiness(for: invalid, language: .en, assets: assets, media: media,
                                                             approvedFacts: facts)
        #expect(invalidResult == .blocked(.invalidCut))
        CamLanguage.$override.withValue(true) {
            #expect(ReviewExportController.Blocker.privatePreviewVoice.reason
                    == "Giọng hệ thống chỉ dùng để xem trước riêng tư và không thể xuất.")
        }
    }

    @Test func unclearedScenePhotoBlocksPreviewAndExportReadiness() throws {
        let root = try temporaryExportFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let package = try unclearedScenePhotoPackage()
        let url = root.appending(path: "UnclearedScene.camstudio", directoryHint: .isDirectory)
        _ = try ProjectPackageIO.save(package, to: url, expecting: nil)
        let reopened = try ProjectPackageIO.read(from: url)
        let document = StudioDocument(package: reopened)
        let episode = try #require(document.activeEpisode)
        let shot = try #require(episode.shots.first)

        let issue = try #require(document.sceneShotIssues[shot.id])
        #expect(issue == .unclearedScenePhoto)
        #expect(issue.reasonText(.en).contains("photo without export rights"))
        #expect(issue.recoveryText(.en).contains("Clear the photo rights"))
        guard case let .scene(scene)? = shot.visual.layers.first else {
            return #expect(Bool(false), "expected a scene shot")
        }
        let context = episode.sceneValidationContext(approvedFacts: episode.brief.facts, assets: reopened.graph.assets)
        #expect(SceneValidator.validate(scene, context: context, mode: .draft).isPass)
        #expect(SceneShotEntry.acceptedScene(in: document, shotID: shot.id) == scene)

        let workspace = ReviewWorkspace()
        workspace.language = .en
        let readiness = ReviewExportController().readiness(in: document, workspace: workspace)
        guard case .blocked(let blocker) = readiness else {
            return #expect(Bool(false), "expected blocked scene-photo readiness")
        }
        #expect(blocker == .unclearedScenePhoto(scene: 1))
        #expect(blocker.reason.contains("Scene 1"))
        #expect(blocker.reason.contains("export rights"))
        #expect(blocker.recovery.contains("Clear the photo rights"))
        #expect(blocker.recovery.contains("replace"))
        #expect(workspace.exportRequest(in: document) == nil)
        #expect(ReviewExportController.readiness(for: episode, language: .en, assets: reopened.graph.assets,
                                                 media: reopened.media, approvedFacts: episode.brief.facts)
                == .blocked(blocker))

        let exportRoot = try temporaryExportFolder()
        defer { try? FileManager.default.removeItem(at: exportRoot) }
        let exporter = ReviewExportController()
        #expect(exporter.export(in: document, workspace: workspace, to: exportRoot, folderName: "Blocked") == nil)
        #expect(exporter.exportStatus == .failed(.blocked(blocker)))
        #expect(exporter.preview(in: document, workspace: workspace) == nil)
        #expect(exporter.previewStatus == .failed(.blocked(blocker)))
        #expect(try FileManager.default.contentsOfDirectory(atPath: exportRoot.path).isEmpty)
    }

    @Test func privateSystemVoicePreviewBlocksExportAndPublishesNothing() async throws {
        let document = StudioDocument()
        let package = try exportFixturePackage(extending: document.package)
        try document.accept(package, undoManager: UndoManager())
        let workspace = ReviewWorkspace()
        workspace.language = .en
        workspace.previewVoice = .privateSystemVoice
        let root = try temporaryExportFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let exporter = ReviewExportController()
        #expect(exporter.readiness(in: document, workspace: workspace) == .blocked(.privatePreviewVoice))
        let task = exporter.export(in: document, workspace: workspace, to: root)
        #expect(task == nil)
        #expect(exporter.exportStatus == .failed(.blocked(.privatePreviewVoice)))
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
        #expect(workspace.exportRequest(in: document) == nil)
    }

    @Test func exportPublishesSelectedEditionAndRefusesExistingFolder() async throws {
        let document = StudioDocument()
        let package = try exportFixturePackage(extending: document.package)
        try document.accept(package, undoManager: UndoManager())
        let workspace = ReviewWorkspace()
        workspace.language = .en
        let root = try temporaryExportFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let shared = try await ExportFixtureSupport.sharedShortRenderedExport(key: "standard", package: package, language: .en)
        let exporter = ReviewExportController(exportOperation: ExportFixtureSupport.operationCopying(shared))
        let task = try #require(exporter.export(in: document, workspace: workspace, to: root))
        await task.value
        guard case .finished(let folder, let movie, let captions, let frames) = exporter.exportStatus else {
            return #expect(Bool(false), "expected finished export, got \(exporter.exportStatus)")
        }
        #expect(folder.lastPathComponent == "Review-en")
        #expect(frames == ExportFixtureSupport.shortFrameCount)
        #expect(movie.lastPathComponent == "review-en.mp4")
        #expect(captions.lastPathComponent == "review-en.srt")
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == ["review-en.mp4", "review-en.srt"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["Review-en"])
        let srt = try String(contentsOf: captions, encoding: .utf8)
        #expect(srt.contains("Đèn Mini"))
        #expect(srt.contains("Warm light."))
        #expect(srt.contains("00:00:00,000 --> 00:00:01,500"))
        let movieBytes = try Data(contentsOf: movie)

        #expect(ReviewExportController.nextAvailableFolderName(base: "Review-en", in: root) == "Review-en-2")
        #expect(exporter.export(in: document, workspace: workspace, to: root) == nil)
        #expect(exporter.exportStatus == .failed(.destinationExists(folderName: "Review-en", suggestion: "Review-en-2")))
        #expect(try Data(contentsOf: movie) == movieBytes)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["Review-en"])

        workspace.language = .vi
        #expect(ReviewExportController.defaultFolderName(for: .vi) == "Review-vi")
    }

    @Test func cancelledExportDrainsWithoutPublishingOrHoldingActivity() async throws {
        let document = StudioDocument()
        let package = try exportFixturePackage(extending: document.package)
        try document.accept(package, undoManager: UndoManager())
        let workspace = ReviewWorkspace()
        let root = try temporaryExportFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let activity = StudioActivity()
        let exporter = ReviewExportController(exportOperation: { _, _, _, _, _, _, _, _, _ in
            try await Task.sleep(for: .seconds(30))
            throw CancellationError()
        }, activity: activity)
        let task = try #require(exporter.export(in: document, workspace: workspace, to: root, folderName: "Cancelled"))
        while !exporter.isExporting { await Task.yield() }
        #expect(activity.isActive(.rendering))
        exporter.cancelExport()
        #expect(exporter.exportStatus == .cancelling)
        await task.value
        #expect(exporter.exportStatus == .cancelled)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
        #expect(!activity.isActive(.rendering))
    }

    @Test func previewRendersOutsideTheProjectAndStopRemovesPrivateFiles() async throws {
        let document = StudioDocument()
        let package = try exportFixturePackage(extending: document.package)
        try document.accept(package, undoManager: UndoManager())
        let original = document.package
        let workspace = ReviewWorkspace()
        workspace.language = .en
        let shared = try await ExportFixtureSupport.sharedShortRenderedExport(key: "standard", package: package, language: .en)
        let exporter = ReviewExportController(exportOperation: ExportFixtureSupport.operationCopying(shared))
        let task = try #require(exporter.preview(in: document, workspace: workspace))
        await task.value
        guard case .ready(let movie, let captions, let folder) = exporter.previewStatus else {
            return #expect(Bool(false), "expected ready preview, got \(exporter.previewStatus)")
        }
        #expect(folder.path.contains("CamStudioPreview-"))
        #expect(FileManager.default.fileExists(atPath: movie.path))
        #expect(FileManager.default.fileExists(atPath: captions.path))
        #expect(document.package.graph.project == original.graph.project)
        #expect(document.package.media == original.media)
        #expect(document.package.graph.assets == original.graph.assets)
        exporter.stopPreview()
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        #expect(exporter.player == nil)
        #expect(exporter.previewStatus == .idle)
    }

    @Test func readyPreviewIsDroppedWhenAcceptedHeadOrEditEpochChanges() async throws {
        let document = StudioDocument()
        let package = try exportFixturePackage(extending: document.package)
        try document.accept(package, undoManager: UndoManager())
        let shared = try await ExportFixtureSupport.sharedShortRenderedExport(key: "standard", package: package, language: .en)
        let exporter = ReviewExportController(exportOperation: ExportFixtureSupport.operationCopying(shared))
        let task = try #require(exporter.preview(in: document, workspace: ReviewWorkspace()))
        await task.value
        guard case .ready(_, _, let folder) = exporter.previewStatus else { return #expect(Bool(false), "preview not ready") }
        exporter.invalidateStalePreview(in: document)
        #expect(exporter.player != nil)
        let snapshot = try await document.snapshot(contentType: .package)
        try await document.apply(snapshot: snapshot, previous: nil)
        exporter.invalidateStalePreview(in: document)
        #expect(exporter.previewStatus == .idle)
        #expect(exporter.player == nil)
        #expect(!FileManager.default.fileExists(atPath: folder.path))

        // A new accepted head (same fixture assets reused by digest) also drops the ready preview.
        let second = ReviewExportController(exportOperation: ExportFixtureSupport.operationCopying(shared))
        let again = try #require(second.preview(in: document, workspace: ReviewWorkspace()))
        await again.value
        guard case .ready = second.previewStatus else { return #expect(Bool(false), "preview not ready") }
        let before = document.head?.id
        try document.accept(try exportFixturePackage(extending: document.package), undoManager: UndoManager())
        #expect(document.head?.id != before)
        second.invalidateStalePreview(in: document)
        #expect(second.previewStatus == .idle)
        #expect(second.player == nil)
    }

    @Test func audioPackConsentShowsExactOfferAndRefusesUnqualifiedVoice() throws {
        let music = AudioPackConsent.musicOffer
        #expect(music.name == MusicPack.name)
        #expect(music.sourceURLs == [MusicPack.source])
        #expect(music.totalBytes == MusicPack.bytes)
        #expect(music.termsURLs == [MusicPack.terms])
        #expect(music.installable)
        let voice = AudioPackConsent.voiceOffer
        #expect(voice.name == VoicePack.engine)
        #expect(voice.totalBytes == VoicePack.offer.totalBytes)
        #expect(Set(voice.termsURLs) == Set(VoicePack.offer.terms))
        #expect(!voice.termsURLs.isEmpty)
        #expect(!voice.sourceURLs.isEmpty)
        #expect(!voice.installable)
        #expect(voice.unavailableReason != nil)

        let packs = AudioPackConsent()
        #expect(throws: AudioPackConsent.Issue.unqualifiedVoice) { try packs.beginConsent(for: .voice) }
        #expect(packs.pendingConsent == nil)
        let root = try temporaryExportFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(throws: AudioPackConsent.Issue.consentRequired) { _ = try packs.approveMusicInstall(in: root) }

        try packs.beginConsent(for: .music)
        #expect(packs.pendingConsent == .music)
        _ = try packs.approveMusicInstall(in: root)
        #expect(packs.pendingConsent == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
        #expect(throws: AudioPackConsent.Issue.consentRequired) { _ = try packs.approveMusicInstall(in: root) }
        CamLanguage.$override.withValue(true) {
            #expect(AudioPackConsent.Issue.unqualifiedVoice.message == "Gói giọng đọc chưa được thẩm định cho bản dựng này.")
        }
    }
}

private extension ReviewExportController.Readiness {
    var blockerReason: String { if case .blocked(let b) = self { b.reason } else { "" } }
    var blockerRecovery: String { if case .blocked(let b) = self { b.recovery } else { "" } }
}

private func temporaryExportFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    return folder
}

private func unclearedScenePhotoPackage() throws -> ProjectPackage {
    let base = try exportFixturePackage()
    let episode = try #require(base.episodes.values.first)
    let png = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jOVsAAAAASUVORK5CYII=")!
    let digest = Asset.sha256(of: png)
    let photo = Asset(digest: digest, kind: .photo, format: .png,
                      provenance: .init(origin: .userImport, source: "Fixture photo", rights: "User confirmed"),
                      exportUse: .unknown)
    let scene = SceneV1(style: .review, palette: ["#101010"],
                        background: .init(top: "#101010", bottom: "#101010"),
                        nodes: [.init(id: "photo", kind: .image, x: 0.25, y: 0.25, w: 0.5, h: 0.5,
                                      assetDigest: digest, fit: .contain)])
    var shots = episode.shots
    let first = shots[0]
    shots[0] = Shot(id: first.id, range: first.range,
                    visual: .init(template: .scene, palette: .neutral, layers: [.scene(scene)]),
                    sceneValidation: nil)
    let updated = Episode(id: episode.id, brief: episode.brief, canonRevisionID: episode.canonRevisionID,
                          shots: shots, editions: episode.editions)
    return try packageWithEpisode(updated, extending: base, assets: [photo], media: [digest: png])
}

func exportFixturePackage(extending base: ProjectPackage = .empty(), languages: [EditionLanguage] = [.en, .vi],
                          separateEditionLineIDs: Bool = false) throws -> ProjectPackage {
    let canon = try #require(base.graph.canonRevisionIDs.first)
    let name = "Đèn Mini"
    let fact = ProductFact(id: UUID(), text: .init(en: "Warm light.", vi: "Ánh đèn ấm."))
    var assets: [Asset] = []
    var media: [String: Data] = [:]
    let productLineID = UUID(), factLineID = UUID()
    let editions = try languages.map { language -> CutEdition in
        let nameLine = ScriptLine(id: separateEditionLineIDs ? UUID() : productLineID, text: name)
        let claim = ScriptLine(id: separateEditionLineIDs ? UUID() : factLineID,
                               text: fact.text[language], factID: fact.id)
        let script = [nameLine, claim]
        let frequency: Double = language == .en ? 700 : 900
        let narration = try FixtureMediaCache.recording("fixture-recording-\(language.rawValue)") {
            let narrationBytes = fixtureToneWAV(frequency: frequency)
            let narrationAsset = Asset(digest: Asset.sha256(of: narrationBytes), kind: .narration, format: .wav,
                                       provenance: .init(origin: .userImport, source: "Fixture recording", rights: "Original test recording"),
                                       exportUse: .cleared)
            return try MediaAdmission.admit(narrationAsset, bytes: narrationBytes)
        }
        let narrationAsset = narration.asset
        let cues = [
            CaptionCue(lineID: nameLine.id, text: name, range: .init(start: 0, end: 72_000)),
            CaptionCue(lineID: claim.id, text: claim.text, range: .init(start: 72_000, end: 144_000)),
        ]
        let draft = CutEdition(language: language, script: script, voice: .recording(assetDigest: narrationAsset.digest), captions: cues)
        let mix = try FixtureMediaCache.mix("fixture-mix-\(language.rawValue)-2") {
            try ReviewAudio.mix(edition: draft, narration: narration, music: nil)
        }
        assets.append(narrationAsset)
        media[narrationAsset.digest] = narration.bytes
        assets.append(mix.asset.asset)
        media[mix.asset.asset.digest] = mix.asset.bytes
        return CutEdition(language: language, script: script, voice: .recording(assetDigest: narrationAsset.digest),
                          captions: cues, mixAssetDigest: mix.asset.asset.digest)
    }
    let shots = (0..<3).map { index in
        Shot(id: UUID(), range: .init(start: index * 300, end: (index + 1) * 300),
             visual: .init(template: .productCard, palette: index == 1 ? .cool : .neutral, layers: [.accent, .productName]))
    }
    let episode = Episode(id: UUID(), brief: .init(text: "Synthetic product review", productName: name, facts: [fact]),
                          canonRevisionID: canon, shots: shots, editions: editions)
    return try packageWithEpisode(episode, extending: base, assets: assets, media: media)
}


