import Foundation
import StudioCore
import Testing

private struct Series {
    let empty = CanonRevision(id: UUID(), facts: [])
    let identity = UUID(), claim = UUID(), visual = UUID(), palette = UUID(), narrator = UUID()
    let photo = Series.asset(.photo, .png, "Original photo")
    let voice = Series.asset(.narration, .wav, "Original recording")
    var assets: [Asset] { [photo, voice] }
    var recording: VoiceBinding { .recording(assetDigest: voice.digest) }
    var proposal: CanonProposal {
        .init(baseRevisionID: empty.id, facts: [
            draft(identity, .productIdentity(name: "Cam Flask")),
            draft(claim, .productClaim(key: "capacity", text: .init(en: "500 mL", vi: "500 mi-li-lít"))),
            draft(visual, .visualReference(assetDigest: photo.digest)),
            draft(palette, .palette(.warm)),
            draft(narrator, .narrator(language: .en, voice: recording)),
        ])
    }

    func draft(_ id: UUID, _ value: CanonValue) -> CanonFact {
        .init(id: id, version: 1, status: .draft, value: value, source: "Reviewed fixture")
    }

    func approved() throws -> CanonRevision { try empty.approving(proposal, assets: assets) }

    func episode(id: UUID = UUID(), canon: UUID, palette: Palette = .warm) -> Episode {
        let brief = ProductBrief(text: "Review the Cam Flask.", productName: "Cam Flask")
        return .init(id: id, brief: brief, canonRevisionID: canon, shots: (0..<3).map { index in
            .init(id: UUID(), range: .init(start: index * 300, end: (index + 1) * 300),
                  visual: .init(template: .photoMotion, palette: palette, layers: [.photo(.init(assetDigest: photo.digest, illustrative: false))]))
        }, editions: { let lineID = UUID(); return [
            .init(language: .en, script: [.init(id: lineID, text: "500 mL", factID: claim)], voice: recording),
            .init(language: .vi, script: [.init(id: lineID, text: "500 mi-li-lít", factID: claim)]),
        ] }())
    }

    private static func asset(_ kind: Asset.Kind, _ format: Asset.Format, _ text: String) -> Asset {
        .init(digest: Asset.sha256(of: Data(text.utf8)), kind: kind, format: format,
              provenance: .init(origin: .userImport, source: "Fixture", rights: "Cleared"), exportUse: .cleared)
    }
}

@Test func canonRetrievalIsTypedAndDraftsNeverBecomeApprovedByReview() throws {
    let fixture = Series()
    #expect(try fixture.empty.review(fixture.proposal, assets: fixture.assets).isEmpty)
    #expect(try fixture.empty.approved(assets: fixture.assets).productName == nil)
    let draftSnapshot = CanonRevision(id: UUID(), facts: fixture.proposal.facts)
    #expect(throws: CanonError.unapprovedFact) { try draftSnapshot.approved(assets: fixture.assets) }

    let approved = try fixture.approved()
    let bytes = try JSONEncoder().encode(approved)
    let reopened = try JSONDecoder().decode(CanonRevision.self, from: bytes)
    let canon = try reopened.approved(assets: fixture.assets)
    #expect(reopened == approved)
    #expect(reopened.id != fixture.empty.id)
    #expect(canon.productName == "Cam Flask")
    #expect(canon.productFacts == [.init(id: fixture.claim, text: .init(en: "500 mL", vi: "500 mi-li-lít"))])
    #expect(canon.visualReferences == [fixture.photo.digest])
    #expect(canon.palette == .warm)
    #expect(canon.narrators == [.en: fixture.recording])
    #expect(reopened.facts.allSatisfy { $0.status == .approved })
}

@Test func conflictingFactEvenWithNewIDNeedsSeparateConfirmationAndKeepsStableID() throws {
    let fixture = Series(), before = try fixture.approved()
    let changed = fixture.draft(UUID(), .productClaim(key: "capacity", text: .init(en: "750 mL", vi: "750 mi-li-lít")))
    let proposed = CanonProposal(baseRevisionID: before.id, facts: [changed])
    let conflicts = try before.review(proposed, assets: fixture.assets)
    #expect(conflicts.map(\.accepted.id) == [fixture.claim])
    #expect(conflicts.map(\.proposed.id) == [changed.id])
    #expect(throws: CanonError.unconfirmedConflicts) { try before.approving(proposed, assets: fixture.assets) }
    let after = try before.approving(proposed, confirming: [fixture.claim], assets: fixture.assets)
    let updated = try #require(after.facts.first { $0.id == fixture.claim })
    #expect(updated.version == 2)
    #expect(updated.value == changed.value)
    #expect(updated.source == changed.source)
    #expect(try before.approved(assets: fixture.assets).productFacts.first?.text.en == "500 mL")
    #expect(throws: CanonError.staleBase) { try after.approving(proposed, assets: fixture.assets) }
}

@Test func canonNeedsResolvedRightsAndExplicitRetirement() throws {
    let fixture = Series(), before = try fixture.approved()
    #expect(throws: CanonError.invalidReference) { try before.approved(assets: [fixture.voice]) }
    #expect(throws: CanonError.invalidReference) { try before.approved(assets: [fixture.photo]) }
    let unreviewed = Asset(digest: fixture.voice.digest, kind: .narration, format: .wav,
                           provenance: fixture.voice.provenance, exportUse: .unknown)
    #expect(throws: CanonError.invalidReference) { try before.approved(assets: [fixture.photo, unreviewed]) }
    let retirement = CanonProposal(baseRevisionID: before.id, facts: [], retiring: [fixture.narrator])
    let after = try before.approving(retirement, assets: fixture.assets)
    #expect(try after.approved(assets: fixture.assets).narrators.isEmpty)
    #expect(after.facts.first { $0.id == fixture.narrator }?.status == .retired)
    #expect(after.facts.first { $0.id == fixture.narrator }?.version == 2)
    #expect(try before.approved(assets: fixture.assets).narrators == [.en: fixture.recording])
}

@Test func continuityPreservesTheOldEpisodePointerAndRequiresApprovedChoices() throws {
    let fixture = Series(), canon = try fixture.approved()
    let earlyCanon = fixture.empty
    let episodeOne = Episode(id: UUID(), brief: .init(text: "Review the Cam Flask.", productName: "Cam Flask"), canonRevisionID: earlyCanon.id)
    let firstID = UUID(), approvalID = UUID()
    let first = episodeOne.record(revisionID: firstID)
    let root = Revision(id: firstID, parentID: nil, snapshot: .init(episodes: [first.reference], canonRevisionID: earlyCanon.id))
    let approval = Revision(id: approvalID, parentID: firstID, snapshot: .init(episodes: [first.reference], canonRevisionID: canon.id))
    let before = PackageGraph(project: .init(id: UUID(), headRevisionID: approvalID, episodeIDs: [episodeOne.id]),
                              revisions: [root, approval], episodes: [first], canonRevisionIDs: [earlyCanon.id, canon.id], assets: fixture.assets)
    let episodeTwo = fixture.episode(canon: canon.id)
    let after = try canon.continuing(with: episodeTwo, in: before)
    try after.validate(extending: before)
    try after.validateCanon([earlyCanon, canon], extending: [earlyCanon, canon])
    #expect(after.project.episodeIDs == [episodeOne.id, episodeTwo.id])
    #expect(after.episodes.first == first)
    #expect(after.revisions.last?.snapshot.episodes.first == first.reference)
    #expect(after.episodes.first?.canonRevisionID == earlyCanon.id)
    #expect(after.episodes.last?.canonRevisionID == canon.id)
    #expect(Set(after.episodes.last?.assetDigests ?? []) == [fixture.photo.digest, fixture.voice.digest])
    #expect(throws: CanonError.continuityMismatch) { try canon.continuing(with: fixture.episode(canon: canon.id, palette: .cool), in: before) }
    #expect(throws: CanonError.continuityMismatch) { try canon.continuing(with: fixture.episode(canon: earlyCanon.id), in: before) }
    #expect(throws: CanonError.invalidEpisodeIndex) { try canon.continuing(with: fixture.episode(canon: canon.id), in: after) }

    let rewritten = CanonRevision(id: canon.id, facts: [])
    #expect(throws: ProjectValidationError.acceptedHistoryChanged) {
        try after.validateCanon([earlyCanon, rewritten], extending: [earlyCanon, canon])
    }

    let retroactivePin = EpisodeRecord(reference: first.reference, canonRevisionID: canon.id, assetDigests: [])
    let malformed = PackageGraph(project: before.project, revisions: before.revisions, episodes: [retroactivePin],
                                 canonRevisionIDs: before.canonRevisionIDs, assets: before.assets)
    #expect(throws: ProjectValidationError.missingCanon) { try malformed.validate() }
}

@Test func continuityValidatesPreplannedCharacterSceneAgainstApprovedCanon() throws {
    let fixture = Series(), baseCanon = try fixture.approved()
    let mira = CharacterDefinition(
        name: "mira", base: "host-v1",
        proportions: ["headScale": 1, "legLength": 1, "shoulderWidth": 1],
        palette: ["accent": "#EAA73F", "hair": "#713E2F", "skin": "#F3BD92", "top": "#55437D", "trousers": "#556348"],
        outfit: ["bottom": "trousers", "top": "apron"],
        poses: ["carry", "idle", "point", "sit", "think", "walk"],
        expressions: ["focused", "happy", "neutral", "sad", "surprised"])
    let proposal = CanonProposal(baseRevisionID: baseCanon.id, facts: [
        fixture.draft(UUID(), .character(mira)),
    ])
    let canon = try baseCanon.approving(proposal, assets: fixture.assets)
    #expect(try canon.approved(assets: fixture.assets).characters["mira"] == mira)

    let episodeOne = Episode(id: UUID(), brief: .init(text: "Review the Cam Flask.", productName: "Cam Flask"),
                             canonRevisionID: fixture.empty.id)
    let firstID = UUID(), approvalID = UUID()
    let first = episodeOne.record(revisionID: firstID)
    let root = Revision(id: firstID, parentID: nil, snapshot: .init(episodes: [first.reference], canonRevisionID: fixture.empty.id))
    let approval = Revision(id: approvalID, parentID: firstID, snapshot: .init(episodes: [first.reference], canonRevisionID: canon.id))
    let before = PackageGraph(project: .init(id: UUID(), headRevisionID: approvalID, episodeIDs: [episodeOne.id]),
                              revisions: [root, approval], episodes: [first],
                              canonRevisionIDs: [fixture.empty.id, canon.id], assets: fixture.assets)
    let scene = SceneV1(style: .flat, nodes: [
        SceneNode(id: "hero", kind: .character, x: 0.26, y: 0.16, size: 0.48,
                  ref: "mira", pose: "point", expression: "happy"),
    ])
    let sceneVisual = ShotVisual(template: .scene, palette: .warm, layers: [.scene(scene)])
    let photoVisual = ShotVisual(template: .photoMotion, palette: .warm,
                                 layers: [.photo(.init(assetDigest: fixture.photo.digest, illustrative: false))])
    let visuals = [sceneVisual, photoVisual, photoVisual]
    let shots = (0..<3).map { index in
        Shot(id: UUID(), range: .init(start: index * 300, end: (index + 1) * 300), visual: visuals[index])
    }
    let episodeTwo = Episode(id: UUID(), brief: .init(text: "Review the Cam Flask.", productName: "Cam Flask"),
                             canonRevisionID: canon.id, shots: shots)
    let after = try canon.continuing(with: episodeTwo, in: before)
    #expect(after.project.episodeIDs == [episodeOne.id, episodeTwo.id])
    #expect(after.episodes.last?.canonRevisionID == canon.id)
    #expect(after.episodes.first == first)
}
