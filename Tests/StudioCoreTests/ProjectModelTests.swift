import Foundation
import StudioCore
import Testing

private func fixture() -> (PackageGraph, EpisodeRecord, Asset) {
    let revisionID = UUID()
    let canonID = UUID()
    let episode = EpisodeRecord(reference: EpisodeReference(episodeID: UUID(), revisionID: revisionID),
                                canonRevisionID: canonID, assetDigests: [])
    let asset = Asset(digest: Asset.sha256(of: Data("abc".utf8)), kind: .photo, format: .png,
                      provenance: .init(origin: .userImport, source: "Original fixture", rights: "Owned"),
                      exportUse: .cleared)
    let project = Project(id: UUID(), headRevisionID: revisionID, episodeIDs: [episode.reference.episodeID])
    let snapshot = RevisionSnapshot(episodes: [episode.reference], canonRevisionID: canonID, assetDigests: [asset.digest])
    let revision = Revision(id: revisionID, parentID: nil, snapshot: snapshot)
    return (PackageGraph(project: project, revisions: [revision], episodes: [episode],
                         canonRevisionIDs: [canonID], assets: [asset]), episode, asset)
}

@Test func decodedProjectPreservesIdentitySaveTokenAndIndex() throws {
    let (graph, _, _) = fixture()
    let data = try JSONEncoder().encode(graph.project)
    let decoded = try JSONDecoder().decode(Project.self, from: data)
    #expect(decoded == graph.project)
    try graph.validate()

    // Decoding untrusted JSON does not admit a graph; both read and write must validate it.
    let newer = Project(formatVersion: Project.audioFormatVersion + 1, id: decoded.id, headRevisionID: decoded.headRevisionID,
                        saveToken: decoded.saveToken, episodeIDs: decoded.episodeIDs)
    let candidate = PackageGraph(project: newer, revisions: graph.revisions, episodes: graph.episodes,
                                 canonRevisionIDs: graph.canonRevisionIDs, assets: graph.assets)
    #expect(throws: ProjectValidationError.unsupportedFormat(Project.audioFormatVersion + 1)) { try candidate.validate() }
}

@Test(arguments: ["formatVersion", "id", "headRevisionID", "saveToken", "episodeIDs"])
func manifestRequiresAllV1Fields(missingKey: String) throws {
    let encoded = try JSONEncoder().encode(PackageGraph.empty().project)
    var manifest = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    manifest.removeValue(forKey: missingKey)
    let incomplete = try JSONSerialization.data(withJSONObject: manifest)
    #expect(throws: DecodingError.self) { try JSONDecoder().decode(Project.self, from: incomplete) }
}

@Test func revisionV1DistinguishesExplicitRootFromMissingParent() throws {
    let root = try #require(PackageGraph.empty().revisions.first)
    let encoded = try JSONEncoder().encode(root)
    var json = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    #expect(json["parentID"] is NSNull)
    #expect(try JSONDecoder().decode(Revision.self, from: encoded) == root)
    json.removeValue(forKey: "parentID")
    let incomplete = try JSONSerialization.data(withJSONObject: json)
    #expect(throws: DecodingError.self) { try JSONDecoder().decode(Revision.self, from: incomplete) }
}

@Test func emptyProjectHasAnAcceptedRootAndCanon() throws {
    let graph = PackageGraph.empty()
    try graph.validate()
    #expect(graph.project.episodeIDs.isEmpty)
    #expect(graph.revisions.count == 1)
    #expect(graph.revisions.first?.parentID == nil)
    #expect(graph.revisions.first?.snapshot.canonRevisionID == graph.canonRevisionIDs.first)
}

@Test func packageRejectsDuplicateEpisodeIndexAndMissingGraphReferences() throws {
    let (graph, episode, asset) = fixture()
    let project = graph.project
    let index = Project(id: project.id, headRevisionID: project.headRevisionID,
                        episodeIDs: Array(repeating: episode.reference.episodeID, count: 2))
    let duplicate = PackageGraph(project: index, revisions: graph.revisions, episodes: [episode],
                                 canonRevisionIDs: graph.canonRevisionIDs, assets: [asset])
    #expect(throws: ProjectValidationError.invalidEpisodeIndex) { try duplicate.validate() }

    let noHead = PackageGraph(project: project, revisions: [], episodes: [episode],
                              canonRevisionIDs: graph.canonRevisionIDs, assets: [asset])
    #expect(throws: ProjectValidationError.missingHead) { try noHead.validate() }
    let noEpisode = PackageGraph(project: project, revisions: graph.revisions, episodes: [],
                                 canonRevisionIDs: graph.canonRevisionIDs, assets: [asset])
    #expect(throws: ProjectValidationError.missingEpisode) { try noEpisode.validate() }
    let noCanon = PackageGraph(project: project, revisions: graph.revisions, episodes: [episode],
                               canonRevisionIDs: [], assets: [asset])
    #expect(throws: ProjectValidationError.missingCanon) { try noCanon.validate() }
    let noAsset = PackageGraph(project: project, revisions: graph.revisions, episodes: [episode],
                               canonRevisionIDs: graph.canonRevisionIDs, assets: [])
    #expect(throws: ProjectValidationError.missingAsset) { try noAsset.validate() }
}

@Test func packageChecksEpisodePinsNotJustTheRevisionSnapshot() throws {
    let (graph, episode, asset) = fixture()
    let unpinned = EpisodeRecord(reference: episode.reference, canonRevisionID: UUID(), assetDigests: [])
    let badCanon = PackageGraph(project: graph.project, revisions: graph.revisions, episodes: [unpinned],
                                canonRevisionIDs: graph.canonRevisionIDs, assets: [asset])
    #expect(throws: ProjectValidationError.missingCanon) { try badCanon.validate() }
    let brokenMedia = EpisodeRecord(reference: episode.reference, canonRevisionID: episode.canonRevisionID,
                                    assetDigests: [String(repeating: "0", count: 64)])
    let badMedia = PackageGraph(project: graph.project, revisions: graph.revisions, episodes: [brokenMedia],
                                canonRevisionIDs: graph.canonRevisionIDs, assets: [asset])
    #expect(throws: ProjectValidationError.missingAsset) { try badMedia.validate() }
}

@Test func packageRejectsDuplicateRevisionsAndDisconnectedCycles() throws {
    let graph = PackageGraph.empty()
    let root = try #require(graph.revisions.first)
    let duplicate = PackageGraph(project: graph.project, revisions: [root, root], episodes: [],
                                 canonRevisionIDs: graph.canonRevisionIDs, assets: [])
    #expect(throws: ProjectValidationError.duplicateRevision) { try duplicate.validate() }
    let first = UUID(), second = UUID()
    let cycle = PackageGraph(project: graph.project, revisions: [
        root,
        Revision(id: first, parentID: second, snapshot: root.snapshot),
        Revision(id: second, parentID: first, snapshot: root.snapshot),
    ], episodes: [], canonRevisionIDs: graph.canonRevisionIDs, assets: [])
    #expect(throws: ProjectValidationError.invalidRevisionTree) { try cycle.validate() }
}

@Test func aRevisionMayReuseAnAncestorEpisodeButNotASiblingEpisode() throws {
    let (graph, episode, asset) = fixture()
    let root = try #require(graph.revisions.first)
    let snapshot = root.snapshot
    let siblingID = UUID()
    let siblingRef = EpisodeReference(episodeID: episode.reference.episodeID, revisionID: siblingID)
    let sibling = Revision(id: siblingID, parentID: root.id,
                           snapshot: .init(episodes: [siblingRef], canonRevisionID: snapshot.canonRevisionID))
    let siblingRecord = EpisodeRecord(reference: siblingRef, canonRevisionID: episode.canonRevisionID, assetDigests: [])
    let childProject = Project(id: graph.project.id, headRevisionID: UUID(), episodeIDs: graph.project.episodeIDs)
    let reused = Revision(id: childProject.headRevisionID, parentID: root.id, snapshot: snapshot)
    let valid = PackageGraph(project: childProject, revisions: [root, reused, sibling],
                             episodes: [episode, siblingRecord], canonRevisionIDs: graph.canonRevisionIDs, assets: [asset])
    try valid.validate()
    let sideways = Revision(id: reused.id, parentID: root.id, snapshot: sibling.snapshot)
    let invalid = PackageGraph(project: childProject, revisions: [root, sideways, sibling],
                               episodes: [episode, siblingRecord], canonRevisionIDs: graph.canonRevisionIDs, assets: [asset])
    #expect(throws: ProjectValidationError.missingEpisode) { try invalid.validate() }
}

@Test func publishRejectsChangedHistoryButAllowsUndoWithAFreshSaveToken() throws {
    let before = PackageGraph.empty()
    let root = try #require(before.revisions.first)
    let child = Revision(id: UUID(), parentID: root.id, snapshot: root.snapshot)
    let after = PackageGraph(project: Project(id: before.project.id, headRevisionID: child.id, episodeIDs: []),
                             revisions: [root, child], episodes: [], canonRevisionIDs: before.canonRevisionIDs, assets: [])
    try after.validate(extending: before)
    let undone = PackageGraph(project: Project(id: before.project.id, headRevisionID: root.id, episodeIDs: []),
                              revisions: after.revisions, episodes: [], canonRevisionIDs: before.canonRevisionIDs, assets: [])
    try undone.validate(extending: after)
    #expect(throws: ProjectValidationError.saveTokenReused) { try after.validate(extending: after) }

    let changedCanon = UUID()
    let rewritten = Revision(id: root.id, parentID: nil, snapshot: .init(episodes: [], canonRevisionID: changedCanon))
    let tampered = PackageGraph(project: undone.project, revisions: [rewritten, child], episodes: [],
                                canonRevisionIDs: before.canonRevisionIDs + [changedCanon], assets: [])
    #expect(throws: ProjectValidationError.acceptedHistoryChanged) { try tampered.validate(extending: after) }
}

@Test func assetLocatorUsesActualLowercaseSHA256AndAClosedFormat() throws {
    let (_, _, asset) = fixture()
    let expected = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
    #expect(asset.digest == expected)
    #expect(try asset.relativePath() == "assets/sha256/ba/\(expected).png")
    try asset.verifyDigest(of: Data("abc".utf8))
    #expect(throws: ProjectValidationError.assetDigestMismatch) { try asset.verifyDigest(of: Data("abd".utf8)) }
}

@Test(arguments: [String(repeating: "A", count: 64), "../../outside", String(repeating: "a", count: 63)])
func invalidDigestCannotBecomeAnAssetPath(digest: String) throws {
    let (_, _, sample) = fixture()
    let asset = Asset(digest: digest, kind: .photo, format: .png, provenance: sample.provenance, exportUse: .cleared)
    #expect(throws: ProjectValidationError.invalidAssetDigest) { try asset.relativePath() }
}

@Test func privatePreviewAndSystemVoiceNeverEnterTheAcceptedPackage() throws {
    let (graph, episode, asset) = fixture()
    let preview = Asset(digest: asset.digest, kind: .narration, format: .wav,
                        provenance: .init(origin: .systemVoice, source: "System Voice", rights: "Private preview"),
                        exportUse: .cleared)
    let candidate = PackageGraph(project: graph.project, revisions: graph.revisions, episodes: [episode],
                                 canonRevisionIDs: graph.canonRevisionIDs, assets: [preview])
    #expect(!preview.isExportable)
    #expect(throws: ProjectValidationError.privateAsset) { try candidate.validate() }
    let unknown = Asset(digest: asset.digest, kind: asset.kind, format: asset.format,
                        provenance: asset.provenance, exportUse: .unknown)
    #expect(!unknown.isExportable)
}

@Test func assetRejectsMissingRightsAndWrongContainerForKind() throws {
    let (_, _, asset) = fixture()
    let noRights = Asset(digest: asset.digest, kind: .photo, format: .png,
                         provenance: .init(origin: .userImport, source: "Original", rights: " "), exportUse: .cleared)
    #expect(throws: ProjectValidationError.invalidAssetProvenance) { try noRights.validate() }
    let wrongFormat = Asset(digest: asset.digest, kind: .photo, format: .wav,
                             provenance: asset.provenance, exportUse: .cleared)
    #expect(throws: ProjectValidationError.invalidAssetFormat) { try wrongFormat.validate() }
}
