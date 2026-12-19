import Foundation
import StudioCore
import StudioMedia
import StudioProject
import StudioProviders
import Testing
@testable import CamStudio

/// Synthetic two-episode package for agent scene acceptance tests. No user data, provider calls or app launch.
private enum AgentAcceptanceFixture {
    struct Fixture {
        let package: ProjectPackage
        let firstEpisode: Episode
        let secondEpisode: Episode
    }

    static func make() throws -> Fixture {
        var package = ProjectPackage.empty()
        let canonID = try #require(package.graph.canonRevisionIDs.first)
        func episode(id: UUID, productName: String) -> Episode {
            let lineID = UUID()
            let editions = [EditionLanguage.en, .vi].map { language in
                CutEdition(language: language, script: [ScriptLine(id: lineID, text: productName)])
            }
            let ranges = [FrameRange(start: 0, end: 2), FrameRange(start: 2, end: 450), FrameRange(start: 450, end: 900)]
            let shots = ranges.map { range in
                Shot(id: UUID(), range: range,
                     visual: .init(template: .productCard, palette: .neutral, layers: [.accent, .productName]))
            }
            return Episode(id: id, brief: .init(text: "Review \(productName)", productName: productName),
                           canonRevisionID: canonID, shots: shots, editions: editions)
        }
        let first = episode(id: UUID(), productName: "First Product")
        package = try packageWithEpisode(first, extending: package)
        let second = episode(id: UUID(), productName: "Second Product")
        package = try packageWithEpisode(second, extending: package)
        return Fixture(package: package, firstEpisode: first, secondEpisode: second)
    }

    static func scene() -> SceneV1 {
        SceneV1(style: .review, palette: ["#101010", "#F5F5F5"],
                background: .init(top: "p0", bottom: "p0"),
                nodes: [
                    .init(id: "bg", kind: .rect, x: 0, y: 0, w: 1, h: 1, fill: "p0"),
                    .init(id: "title", kind: .text, x: 0.5, y: 0.4, slot: .productName,
                          size: 0.08, color: "p1", align: .center, weight: .bold),
                ])
    }
}

private func packageFileContents(_ url: URL) throws -> [String: Data] {
    var contents: [String: Data] = [:]
    let root = url.standardizedFileURL.path
    if let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey]) {
        while let file = enumerator.nextObject() as? URL {
            guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { continue }
            let key = String(file.standardizedFileURL.path.dropFirst(root.count))
            contents[key] = try Data(contentsOf: file)
        }
    }
    return contents
}

private func temporaryPackageRoot() throws -> URL {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    return root
}

private func acceptedScene(in episode: Episode, shotID: UUID) -> SceneV1? {
    guard let shot = episode.shots.first(where: { $0.id == shotID }) else { return nil }
    for layer in shot.visual.layers {
        if case let .scene(scene) = layer { return scene }
    }
    return nil
}

@Suite @MainActor struct AgentSceneAcceptanceTests {
    @Test func scopedIdentityAppliesOneRevisionOnlyToTargetShotAndEpisode() async throws {
        let fixture = try AgentAcceptanceFixture.make()
        let document = StudioDocument(package: fixture.package)
        let base = try #require(document.head)
        let targetEpisode = try #require(document.activeEpisode)
        #expect(targetEpisode.id == fixture.secondEpisode.id)
        let targetShot = try #require(targetEpisode.shots.first)
        let untouchedShot = targetEpisode.shots[1]
        let beforeRevisions = document.package.graph.revisions
        let beforeAssets = document.package.graph.assets
        let beforeMedia = document.package.media
        let scene = AgentAcceptanceFixture.scene()
        let session = ReviewSession()
        let undo = UndoManager()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()

        // A mismatched shot target is refused as stale without changing the document.
        var wrongOutcome: ReviewSession.SceneAcceptanceOutcome?
        let wrong = session.acceptSceneShot(scene, shotID: UUID(), baseRevisionID: base.id, in: document,
                                            undo: undo, activity: ProviderActivity(), studioActivity: StudioActivity(),
                                            finish: { wrongOutcome = $0 })
        #expect(wrong == nil)
        #expect(wrongOutcome == .stale)
        #expect(document.head?.id == base.id)

        var outcome: ReviewSession.SceneAcceptanceOutcome?
        let accept = try #require(session.acceptSceneShot(scene, shotID: targetShot.id, baseRevisionID: base.id,
                                                          in: document, undo: undo, activity: ProviderActivity(),
                                                          studioActivity: StudioActivity(),
                                                          finish: { outcome = $0 }))
        await accept.value
        undo.endUndoGrouping()
        #expect(outcome == .committed(scene))
        #expect(session.sceneStatus == .accepted)

        let head = try #require(document.head)
        #expect(head.parentID == base.id)
        #expect(document.package.graph.revisions.count == beforeRevisions.count + 1)
        let updated = try #require(document.activeEpisode)
        #expect(updated.id == targetEpisode.id)
        let acceptedShot = try #require(updated.shots.first)
        #expect(acceptedScene(in: updated, shotID: targetShot.id) == scene)
        #expect(acceptedShot.sceneValidation?.isPass == true)
        #expect(updated.shots[1] == untouchedShot)
        #expect(updated.shots[2] == targetEpisode.shots[2])
        #expect(updated.editions == targetEpisode.editions)
        let digest = try #require(acceptedShot.renderAssetDigest)
        #expect(Asset.sha256(of: try #require(document.package.media[digest])) == digest)
        #expect(document.package.graph.assets.filter { $0.digest == digest }.count == 1)
        #expect(beforeAssets.allSatisfy { asset in document.package.graph.assets.contains(asset) })
        #expect(beforeMedia.allSatisfy { document.package.media[$0.key] == $0.value })
        let firstRef = try #require(head.snapshot.episodes.first { $0.episodeID == fixture.firstEpisode.id })
        #expect(document.package.episodes[firstRef] == fixture.firstEpisode)
    }

    @Test func noOpAcceptanceKeepsHeadHistoryMediaAndEpochUnchanged() async throws {
        let fixture = try AgentAcceptanceFixture.make()
        let document = StudioDocument(package: fixture.package)
        let base = try #require(document.head)
        let targetEpisode = try #require(document.activeEpisode)
        let targetShot = try #require(targetEpisode.shots.first)
        let scene = AgentAcceptanceFixture.scene()
        let session = ReviewSession()
        let undo = UndoManager()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        var firstOutcome: ReviewSession.SceneAcceptanceOutcome?
        let first = try #require(session.acceptSceneShot(scene, shotID: targetShot.id, baseRevisionID: base.id,
                                                         in: document, undo: undo,
                                                         studioActivity: StudioActivity(),
                                                         finish: { firstOutcome = $0 }))
        await first.value
        undo.endUndoGrouping()
        #expect(firstOutcome == .committed(scene))

        let acceptedHead = try #require(document.head)
        let acceptedEpisode = try #require(document.activeEpisode)
        let acceptedEpoch = document.editEpoch
        let revisions = document.package.graph.revisions
        let assets = document.package.graph.assets
        let media = document.package.media

        var secondOutcome: ReviewSession.SceneAcceptanceOutcome?
        let second = session.acceptSceneShot(scene, shotID: targetShot.id, baseRevisionID: acceptedHead.id,
                                             in: document, undo: undo, studioActivity: StudioActivity(),
                                             finish: { secondOutcome = $0 })
        #expect(second == nil)
        #expect(secondOutcome == .noChange)
        #expect(session.sceneStatus == .noChange)
        #expect(document.head?.id == acceptedHead.id)
        #expect(document.editEpoch == acceptedEpoch)
        #expect(document.package.graph.revisions == revisions)
        #expect(document.package.graph.assets == assets)
        #expect(document.package.media == media)
        #expect(document.activeEpisode == acceptedEpisode)
        #expect(acceptedScene(in: acceptedEpisode, shotID: targetShot.id) == scene)
    }

    @Test func acceptanceCommitReusesExistingShotRenderAssetWithoutDuplicatingMedia() async throws {
        let fixture = try AgentAcceptanceFixture.make()
        let document = StudioDocument(package: fixture.package)
        let base = try #require(document.head)
        let targetEpisode = try #require(document.activeEpisode)
        let targetShot = try #require(targetEpisode.shots.first)
        let scene = AgentAcceptanceFixture.scene()
        let session = ReviewSession()
        let undo = UndoManager()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        var firstOutcome: ReviewSession.SceneAcceptanceOutcome?
        let first = try #require(session.acceptSceneShot(scene, shotID: targetShot.id, baseRevisionID: base.id,
                                                         in: document, undo: undo,
                                                         studioActivity: StudioActivity(),
                                                         finish: { firstOutcome = $0 }))
        await first.value
        undo.endUndoGrouping()
        #expect(firstOutcome == .committed(scene))
        let firstHead = try #require(document.head)
        let acceptedEpisode = try #require(document.activeEpisode)
        let firstDigest = try #require(acceptedEpisode.shots.first?.renderAssetDigest)
        let storedAsset = try #require(document.package.graph.assets.first { $0.digest == firstDigest })
        let storedBytes = try #require(document.package.media[firstDigest])
        let assetsAfterFirst = document.package.graph.assets
        let mediaAfterFirst = document.package.media

        undo.undo()
        #expect(document.head?.id == base.id)
        #expect(document.activeEpisode == targetEpisode)

        // The acceptance commit path reuses an already stored identical content-addressed render asset.
        let admitted = try MediaAdmission.admit(storedAsset, bytes: storedBytes)
        let replayUndo = UndoManager()
        replayUndo.groupsByEvent = false
        replayUndo.beginUndoGrouping()
        try session.commit(acceptedEpisode, adding: [admitted], in: document, undo: replayUndo)
        replayUndo.endUndoGrouping()
        let replayHead = try #require(document.head)
        #expect(replayHead.id != firstHead.id)
        #expect(replayHead.parentID == base.id)
        #expect(document.package.graph.revisions.contains { $0.id == firstHead.id })
        #expect(document.package.graph.assets == assetsAfterFirst)
        #expect(document.package.media == mediaAfterFirst)
        #expect(document.activeEpisode?.shots.first?.renderAssetDigest == firstDigest)
        #expect(document.package.graph.assets.filter { $0.digest == firstDigest }.count == 1)
    }

    @Test func staleAndDirtyDocumentRefusesWithoutDiscardingLocalEdit() async throws {
        let fixture = try AgentAcceptanceFixture.make()
        let root = try temporaryPackageRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "Dirty.camstudio", directoryHint: .isDirectory)
        let saved = try ProjectPackageIO.save(fixture.package, to: url, expecting: nil)
        let reopened = try ProjectPackageIO.read(from: url)
        let token = reopened.graph.project.saveToken
        let document = StudioDocument(package: reopened, documentURL: url)
        try await document.apply(snapshot: .init(package: reopened, publicationToken: token,
                                                 openedToken: token, documentURL: url), previous: nil)
        let oldHead = try #require(document.head)
        let targetEpisode = try #require(document.activeEpisode)
        let targetShot = try #require(targetEpisode.shots.first)
        let diskBefore = try packageFileContents(url)
        let undo = UndoManager()

        // A local unsaved edit moves the live head and edit generation without touching disk.
        let edited = Episode(id: targetEpisode.id,
                             brief: .init(text: "Unsaved local edit", productName: targetEpisode.brief.productName,
                                          facts: targetEpisode.brief.facts),
                             canonRevisionID: targetEpisode.canonRevisionID, shots: targetEpisode.shots,
                             editions: targetEpisode.editions)
        try document.accept(try packageWithEpisode(edited, extending: document.package), undoManager: undo)
        let dirtyHead = try #require(document.head)
        #expect(dirtyHead.id != oldHead.id)
        #expect(document.activeEpisode?.brief.text == "Unsaved local edit")

        let session = ReviewSession()
        var outcome: ReviewSession.SceneAcceptanceOutcome?
        let accept = session.acceptSceneShot(AgentAcceptanceFixture.scene(), shotID: targetShot.id,
                                             baseRevisionID: oldHead.id, in: document, undo: UndoManager(),
                                             studioActivity: StudioActivity(),
                                             finish: { outcome = $0 })
        #expect(accept == nil)
        #expect(outcome == .stale)
        #expect(session.sceneStatus == .stale)
        #expect(document.head?.id == dirtyHead.id)
        #expect(document.activeEpisode?.brief.text == "Unsaved local edit")
        #expect(try packageFileContents(url) == diskBefore)
        #expect(saved.graph.project.id == reopened.graph.project.id)
    }

    @Test func busyActivityOrActiveAcceptanceRefusesWithoutTouchingDocument() throws {
        let fixture = try AgentAcceptanceFixture.make()
        let document = StudioDocument(package: fixture.package)
        let base = try #require(document.head)
        let targetShot = try #require(document.activeEpisode?.shots.first)
        let scene = AgentAcceptanceFixture.scene()
        let revisions = document.package.graph.revisions
        let assets = document.package.graph.assets

        let busyActivity = ProviderActivity()
        let busyID = UUID()
        #expect(busyActivity.claim(busyID))
        let firstSession = ReviewSession()
        var activityOutcome: ReviewSession.SceneAcceptanceOutcome?
        let refused = firstSession.acceptSceneShot(scene, shotID: targetShot.id, baseRevisionID: base.id,
                                                  in: document, undo: UndoManager(), activity: busyActivity,
                                                  studioActivity: StudioActivity(),
                                                  finish: { activityOutcome = $0 })
        #expect(refused == nil)
        #expect(activityOutcome == .failed)
        #expect(firstSession.sceneStatus == .failure(.busy))
        #expect(document.head?.id == base.id)
        #expect(document.package.graph.revisions == revisions)
        #expect(document.package.graph.assets == assets)
        #expect(!document.isAcceptingScene)
        busyActivity.release(busyID)

        #expect(document.beginSceneAcceptance())
        defer { document.endSceneAcceptance() }
        let secondSession = ReviewSession()
        var documentOutcome: ReviewSession.SceneAcceptanceOutcome?
        let blocked = secondSession.acceptSceneShot(scene, shotID: targetShot.id, baseRevisionID: base.id,
                                                    in: document, undo: UndoManager(),
                                                    studioActivity: StudioActivity(),
                                                    finish: { documentOutcome = $0 })
        #expect(blocked == nil)
        #expect(documentOutcome == .failed)
        #expect(document.head?.id == base.id)
        #expect(document.package.graph.revisions == revisions)
        #expect(document.package.graph.assets == assets)
    }

    @Test func cancellationBeforeApplyLeavesDocumentAndSavedPackageUnchanged() async throws {
        let fixture = try AgentAcceptanceFixture.make()
        let root = try temporaryPackageRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "Cancel.camstudio", directoryHint: .isDirectory)
        _ = try ProjectPackageIO.save(fixture.package, to: url, expecting: nil)
        let reopened = try ProjectPackageIO.read(from: url)
        let token = reopened.graph.project.saveToken
        let held = HeldCommitCoordinator()
        let document = StudioDocument(package: reopened, documentURL: url, coordinator: { held })
        try await document.apply(snapshot: .init(package: reopened, publicationToken: token,
                                                 openedToken: token, documentURL: url), previous: nil)
        let oldHead = try #require(document.head)
        let targetEpisode = try #require(document.activeEpisode)
        let targetShot = try #require(targetEpisode.shots.first)
        let diskBefore = try packageFileContents(url)
        let session = ReviewSession()
        let renderingActivity = StudioActivity()
        let providerActivity = ProviderActivity()
        var outcome: ReviewSession.SceneAcceptanceOutcome?
        let accept = try #require(session.acceptSceneShot(AgentAcceptanceFixture.scene(),
                                                          shotID: targetShot.id, baseRevisionID: oldHead.id,
                                                          in: document, undo: UndoManager(),
                                                          activity: providerActivity,
                                                          studioActivity: renderingActivity,
                                                          finish: { outcome = $0 }))
        await held.waitForEntry()
        #expect(session.sceneStatus == .accepting)
        #expect(document.isAcceptingScene)
        #expect(renderingActivity.isActive(.rendering))

        var secondOutcome: ReviewSession.SceneAcceptanceOutcome?
        let second = session.acceptSceneShot(AgentAcceptanceFixture.scene(), shotID: targetShot.id,
                                             baseRevisionID: oldHead.id, in: document, undo: UndoManager(),
                                             activity: ProviderActivity(), studioActivity: StudioActivity(),
                                             finish: { secondOutcome = $0 })
        #expect(second == nil)
        #expect(secondOutcome == .failed)

        session.cancelSceneGeneration()
        #expect(session.sceneStatus == .failure(.cancelled))
        #expect(outcome == .cancelled)
        held.release()
        await accept.value
        #expect(outcome == .cancelled)
        #expect(document.head?.id == oldHead.id)
        #expect(document.package.graph.revisions.count == reopened.graph.revisions.count)
        #expect(document.activeEpisode == targetEpisode)
        #expect(!document.isAcceptingScene)
        #expect(!renderingActivity.isActive(.rendering))
        #expect(!providerActivity.busy)
        #expect(try packageFileContents(url) == diskBefore)
        let reopenedAgain = try ProjectPackageIO.read(from: url)
        #expect(reopenedAgain.graph.project.headRevisionID == oldHead.id)
        #expect(acceptedScene(in: try #require(reopenedAgain.episodes.values.first), shotID: targetShot.id) == nil)
    }

    @Test func undoRedoRestoresBaseAndAcceptedSceneWithoutDeletingHistory() async throws {
        let fixture = try AgentAcceptanceFixture.make()
        let document = StudioDocument(package: fixture.package)
        let base = try #require(document.head)
        let targetEpisode = try #require(document.activeEpisode)
        let targetShot = try #require(targetEpisode.shots.first)
        let scene = AgentAcceptanceFixture.scene()
        let session = ReviewSession()
        let undo = UndoManager()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        var outcome: ReviewSession.SceneAcceptanceOutcome?
        let accept = try #require(session.acceptSceneShot(scene, shotID: targetShot.id, baseRevisionID: base.id,
                                                          in: document, undo: undo,
                                                          studioActivity: StudioActivity(),
                                                          finish: { outcome = $0 }))
        await accept.value
        undo.endUndoGrouping()
        #expect(outcome == .committed(scene))
        let acceptedHead = try #require(document.head)
        let acceptedEpisode = try #require(document.activeEpisode)
        let historyCount = document.package.graph.revisions.count

        undo.undo()
        #expect(document.head?.id == base.id)
        #expect(document.activeEpisode == targetEpisode)
        #expect(session.sceneStatus == .undone)
        #expect(document.package.graph.revisions.count == historyCount)
        #expect(document.package.graph.revisions.contains { $0.id == acceptedHead.id })

        undo.redo()
        #expect(document.head?.id == acceptedHead.id)
        #expect(document.activeEpisode == acceptedEpisode)
        #expect(session.sceneStatus == .accepted)
        #expect(document.package.graph.revisions.count == historyCount)
        #expect(acceptedScene(in: acceptedEpisode, shotID: targetShot.id) == scene)
    }


    @Test func appApprovedSceneUsesScopedAcceptPathAndReportsLiveResult() async throws {
        try await StyleRelease.$override.withValue([.review: true]) {
            let fixture = try AgentAcceptanceFixture.make()
            let root = try temporaryPackageRoot()
            defer { try? FileManager.default.removeItem(at: root) }
            let url = root.appending(path: "Approved.camstudio", directoryHint: .isDirectory)
            _ = try ProjectPackageIO.save(fixture.package, to: url, expecting: nil)
            let saved = try ProjectPackageIO.read(from: url)
            let token = saved.graph.project.saveToken
            let document = StudioDocument(package: saved, documentURL: url)
            try await document.apply(snapshot: .init(package: saved, publicationToken: token,
                                                     openedToken: token, documentURL: url), previous: nil)
            let base = try #require(document.head)
            let episode = try #require(document.activeEpisode)
            let shot = try #require(episode.shots.first)
            let scene = AgentAcceptanceFixture.scene()
            let target = Target(projectID: saved.graph.project.id, episodeID: episode.id, shotID: shot.id,
                                baseRevisionID: base.id, saveToken: token)
            let context = episode.sceneValidationContext(approvedFacts: [], assets: saved.graph.assets,
                                                          characters: [:], releasedStyles: [.review])
            let candidate = try SceneCandidate.validate(scene.canonicalBytes, context: context)
            let application = SceneApprovalApplication(
                requestID: UUID(), physicalPackagePath: url.path, target: target,
                documentIdentity: ObjectIdentifier(document), expectedEditEpoch: document.editEpoch,
                deadline: ContinuousClock.now + .seconds(60),
                candidate: candidate, findings: [], isNoChange: false)
            let session = ReviewSession()
            let undo = UndoManager()
            undo.groupsByEvent = false
            undo.beginUndoGrouping()
            var guardCalls = 0
            let result = await session.acceptApprovedScene(
                application, in: document, undo: undo, activity: ProviderActivity(), studioActivity: StudioActivity(),
                isLive: { guardCalls += 1; return nil })
            undo.endUndoGrouping()
            let head = try #require(document.head)
            let digest = try #require(document.activeEpisode?.shots.first?.renderAssetDigest)
            #expect(guardCalls == 1)
            #expect(result == .success(.init(outcome: "applied", revisionID: head.id, renderAssetDigest: digest)))
            #expect(head.parentID == base.id)
            #expect(acceptedScene(in: try #require(document.activeEpisode), shotID: shot.id) == scene)
            #expect(document.activeEpisode?.shots.first?.sceneValidation?.isPass == true)
            #expect(session.sceneStatus == .accepted)

            undo.undo()
            #expect(document.head?.id == base.id)
            #expect(acceptedScene(in: try #require(document.activeEpisode), shotID: shot.id) == nil)
            undo.redo()
            #expect(document.head?.id == head.id)
            #expect(acceptedScene(in: try #require(document.activeEpisode), shotID: shot.id) == scene)

            // Normal app save persists the accepted head; an identical candidate returns noChange after the live guard.
            let persisted = try ProjectPackageIO.save(document.package, to: url, expecting: token)
            let persistedToken = persisted.graph.project.saveToken
            let reopened = try ProjectPackageIO.read(from: url)
            let nextDocument = StudioDocument(package: reopened, documentURL: url)
            try await nextDocument.apply(snapshot: .init(package: reopened, publicationToken: persistedToken,
                                                         openedToken: persistedToken, documentURL: url), previous: nil)
            let nextEpisode = try #require(nextDocument.activeEpisode)
            let nextContext = nextEpisode.sceneValidationContext(approvedFacts: [], assets: reopened.graph.assets,
                                                                  characters: [:], releasedStyles: [.review])
            let nextCandidate = try SceneCandidate.validate(scene.canonicalBytes, context: nextContext)
            let noChangeTarget = Target(projectID: reopened.graph.project.id, episodeID: nextEpisode.id, shotID: shot.id,
                                        baseRevisionID: head.id, saveToken: persistedToken)
            let noChange = SceneApprovalApplication(
                requestID: UUID(), physicalPackagePath: url.path, target: noChangeTarget,
                documentIdentity: ObjectIdentifier(nextDocument), expectedEditEpoch: nextDocument.editEpoch,
                deadline: ContinuousClock.now + .seconds(60),
                candidate: nextCandidate, findings: [], isNoChange: true)
            let revisions = nextDocument.package.graph.revisions
            let assets = nextDocument.package.graph.assets
            guardCalls = 0
            let noChangeResult = await session.acceptApprovedScene(
                noChange, in: nextDocument, undo: undo, activity: ProviderActivity(), studioActivity: StudioActivity(),
                isLive: { guardCalls += 1; return nil })
            #expect(guardCalls == 1)
            #expect(noChangeResult == .success(.init(outcome: "noChange", revisionID: head.id, renderAssetDigest: digest)))
            #expect(nextDocument.head?.id == head.id)
            #expect(nextDocument.package.graph.revisions == revisions)
            #expect(nextDocument.package.graph.assets == assets)
            #expect(session.sceneStatus == .noChange)

            let revokedResult = await session.acceptApprovedScene(
                noChange, in: nextDocument, undo: undo, activity: ProviderActivity(), studioActivity: StudioActivity(),
                isLive: { .cancelled })
            #expect(revokedResult == .failure(.cancelled))
            #expect(nextDocument.head?.id == head.id)
            #expect(nextDocument.package.graph.revisions == revisions)
            #expect(nextDocument.package.graph.assets == assets)
        }
    }

    @Test func revokedApprovedSceneBeforeApplyLeavesDocumentUnchanged() async throws {
        try await StyleRelease.$override.withValue([.review: true]) {
            let fixture = try AgentAcceptanceFixture.make()
            let root = try temporaryPackageRoot()
            defer { try? FileManager.default.removeItem(at: root) }
            let url = root.appending(path: "Revoked.camstudio", directoryHint: .isDirectory)
            _ = try ProjectPackageIO.save(fixture.package, to: url, expecting: nil)
            let saved = try ProjectPackageIO.read(from: url)
            let token = saved.graph.project.saveToken
            let document = StudioDocument(package: saved, documentURL: url)
            try await document.apply(snapshot: .init(package: saved, publicationToken: token,
                                                     openedToken: token, documentURL: url), previous: nil)
            let base = try #require(document.head)
            let episode = try #require(document.activeEpisode)
            let shot = try #require(episode.shots.first)
            let target = Target(projectID: saved.graph.project.id, episodeID: episode.id, shotID: shot.id,
                                baseRevisionID: base.id, saveToken: token)
            let context = episode.sceneValidationContext(approvedFacts: [], assets: saved.graph.assets,
                                                          characters: [:], releasedStyles: [.review])
            let candidate = try SceneCandidate.validate(AgentAcceptanceFixture.scene().canonicalBytes, context: context)
            let application = SceneApprovalApplication(
                requestID: UUID(), physicalPackagePath: url.path, target: target,
                documentIdentity: ObjectIdentifier(document), expectedEditEpoch: document.editEpoch,
                deadline: ContinuousClock.now + .seconds(60),
                candidate: candidate, findings: [], isNoChange: false)
            let session = ReviewSession()
            let undo = UndoManager()
            let result = await session.acceptApprovedScene(
                application, in: document, undo: undo, activity: ProviderActivity(), studioActivity: StudioActivity(),
                isLive: { .cancelled })
            #expect(result == .failure(.cancelled))
            #expect(document.head?.id == base.id)
            #expect(document.package.graph.revisions == saved.graph.revisions)
            #expect(document.package.graph.assets == saved.graph.assets)
            #expect(document.activeEpisode == episode)
            #expect(!document.isAcceptingScene)
            #expect(!session.isSceneRunning)
        }
    }

    @Test func savedContextStaysOnSavedHeadUntilNormalAppSavePersistsAcceptance() async throws {
        let fixture = try AgentAcceptanceFixture.make()
        let root = try temporaryPackageRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "SavedContext.camstudio", directoryHint: .isDirectory)
        let saved = try ProjectPackageIO.save(fixture.package, to: url, expecting: nil)
        let reopened = try ProjectPackageIO.read(from: url)
        let token = reopened.graph.project.saveToken
        let document = StudioDocument(package: reopened, documentURL: url)
        try await document.apply(snapshot: .init(package: reopened, publicationToken: token,
                                                 openedToken: token, documentURL: url), previous: nil)
        let oldHead = try #require(document.head)
        let targetEpisode = try #require(document.activeEpisode)
        #expect(targetEpisode.id == fixture.secondEpisode.id)
        let targetShot = try #require(targetEpisode.shots.first)
        let scene = AgentAcceptanceFixture.scene()

        let before = try SceneProjectContext.read(from: url, episodeID: targetEpisode.id)
        #expect(before.target.episodeID == targetEpisode.id)
        #expect(before.target.baseRevisionID == oldHead.id)
        #expect(before.target.saveToken == token)
        let beforeShot = try #require(before.context.shots.first { $0.shotID == targetShot.id })
        #expect(beforeShot.template == .productCard)
        #expect(beforeShot.acceptedStyle == nil)
        let firstBefore = try SceneProjectContext.read(from: url, episodeID: fixture.firstEpisode.id)
        let diskBefore = try packageFileContents(url)

        let session = ReviewSession()
        let undo = UndoManager()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        var outcome: ReviewSession.SceneAcceptanceOutcome?
        let accept = try #require(session.acceptSceneShot(scene, shotID: targetShot.id, baseRevisionID: oldHead.id,
                                                          in: document, undo: undo,
                                                          studioActivity: StudioActivity(),
                                                          finish: { outcome = $0 }))
        await accept.value
        undo.endUndoGrouping()
        #expect(outcome == .committed(scene))

        // Application is visible in the open document, but CLI context still reads the prior saved snapshot.
        #expect(acceptedScene(in: try #require(document.activeEpisode), shotID: targetShot.id) == scene)
        let unsaved = try SceneProjectContext.read(from: url, episodeID: targetEpisode.id)
        #expect(unsaved.target.baseRevisionID == oldHead.id)
        #expect(unsaved.target.saveToken == token)
        let unsavedShot = try #require(unsaved.context.shots.first { $0.shotID == targetShot.id })
        #expect(unsavedShot.template == .productCard)
        #expect(unsavedShot.acceptedStyle == nil)
        #expect(try packageFileContents(url) == diskBefore)

        // The existing app save path persists the accepted head and issues a fresh witness.
        let persisted = try ProjectPackageIO.save(document.package, to: url, expecting: token)
        let acceptedHead = try #require(document.head)
        let after = try SceneProjectContext.read(from: url, episodeID: targetEpisode.id)
        #expect(after.target.baseRevisionID == acceptedHead.id)
        #expect(after.target.saveToken == persisted.graph.project.saveToken)
        #expect(after.target.saveToken != token)
        let afterShot = try #require(after.context.shots.first { $0.shotID == targetShot.id })
        #expect(afterShot.template == .scene)
        #expect(afterShot.acceptedStyle == .review)
        #expect(after.context.shots.count == targetEpisode.shots.count)
        let firstAfter = try SceneProjectContext.read(from: url, episodeID: fixture.firstEpisode.id)
        #expect(firstAfter.context.productName == firstBefore.context.productName)
        #expect(firstAfter.context.shots.map(\.shotID) == firstBefore.context.shots.map(\.shotID))
        #expect(firstAfter.context.shots.map(\.template) == firstBefore.context.shots.map(\.template))
        #expect(firstAfter.context.shots.map(\.acceptedStyle) == firstBefore.context.shots.map(\.acceptedStyle))
        #expect(firstAfter.context.lines == firstBefore.context.lines)
        #expect(saved.graph.project.id == reopened.graph.project.id)
    }
}
