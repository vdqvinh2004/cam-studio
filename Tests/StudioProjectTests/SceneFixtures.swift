import Foundation
import StudioCore
import StudioProject
import Testing

/// Synthetic saved cut, including one pinned older episode and one legacy unpaired line.
struct SceneFixtures {
    let package: ProjectPackage
    let firstID = UUID(), secondID = UUID()
    let firstShotID = UUID(), sceneShotID = UUID()
    let firstLineID = UUID(), secondLineID = UUID(), unpairedLineID = UUID()
    let firstFactID = UUID(), secondFactID = UUID(), briefFactID = UUID()
    let pendingPhoto: Asset
    let otherEpisodePhoto: Asset
    let canonPhoto: Asset

    init() throws {
        func photo(_ base64: String, use: Asset.ExportUse) throws -> (Asset, Data) {
            let bytes = try #require(Data(base64Encoded: base64))
            return (Asset(digest: Asset.sha256(of: bytes), kind: .photo, format: .png,
                          provenance: .init(origin: .userImport, source: "Hidden synthetic source", rights: "Synthetic fixture"),
                          exportUse: use), bytes)
        }
        let (pending, pink) = try photo("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC", use: .unknown)
        let (other, green) = try photo("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNg+M8AAAICAQB7CYF4AAAAAElFTkSuQmCC", use: .cleared)
        let (pinned, blue) = try photo("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNgYPgPAAEDAQAIicLsAAAAAElFTkSuQmCC", use: .cleared)
        pendingPhoto = pending
        otherEpisodePhoto = other
        canonPhoto = pinned

        func approved(_ value: CanonValue, id: UUID = UUID()) -> CanonFact {
            .init(id: id, version: 1, status: .approved, value: value, source: "Hidden synthetic canon source")
        }
        func host(pose: String) -> CharacterDefinition {
            .init(name: "host", base: "host-v1", proportions: ["headScale": 1, "legLength": 1, "shoulderWidth": 1],
                  palette: ["accent": "#224488", "hair": "#112233", "skin": "#EECCAA", "top": "#DDCC44", "trousers": "#222244"],
                  outfit: ["top": "tee", "bottom": "trousers"], poses: [pose], expressions: ["neutral"])
        }
        let firstFact = LocalizedText(en: "First episode claim", vi: "Thông tin tập một")
        let secondFact = LocalizedText(en: "Second episode claim", vi: "Thông tin tập hai")
        let briefFact = LocalizedText(en: "Selected product detail", vi: "Chi tiết sản phẩm")
        let oldCanon = CanonRevision(id: UUID(), facts: [
            approved(.productClaim(key: "episode-one", text: firstFact), id: firstFactID),
            approved(.character(host(pose: "idle"))),
        ])
        let currentCanon = CanonRevision(id: UUID(), facts: [
            approved(.productClaim(key: "episode-two", text: secondFact), id: secondFactID),
            approved(.character(host(pose: "point"))), approved(.visualReference(assetDigest: pinned.digest)),
        ])
        let card = ShotVisual(template: .productCard, palette: .neutral, layers: [.productName])
        let still = ShotVisual(template: .photoMotion, palette: .neutral,
                               layers: [.photo(.init(assetDigest: other.digest, illustrative: false))])
        let scene = ShotVisual(template: .scene, palette: .warm, layers: [
            .scene(Self.scene(style: .motion, photoDigest: pending.digest, lineID: secondLineID)),
        ], grade: .brighter)
        let first = Episode(id: firstID, brief: .init(text: "Hidden off-scope brief", productName: "Privacy Canary One"),
                            canonRevisionID: oldCanon.id, shots: [
                                .init(id: firstShotID, range: .init(start: 0, end: 300), visual: still),
                                .init(id: UUID(), range: .init(start: 300, end: 600), visual: card),
                                .init(id: UUID(), range: .init(start: 600, end: 900), visual: card),
                            ], editions: [
                                .init(language: .en, script: [.init(id: firstLineID, text: firstFact.en, factID: firstFactID)]),
                                .init(language: .vi, script: [.init(id: firstLineID, text: firstFact.vi, factID: firstFactID)]),
                            ])
        let second = Episode(id: secondID, brief: .init(text: "Hidden selected brief", productName: "Studio Sample",
                                                       facts: [.init(id: briefFactID, text: briefFact)]),
                             canonRevisionID: currentCanon.id, shots: [
                                .init(id: UUID(), range: .init(start: 0, end: 300), visual: card),
                                .init(id: sceneShotID, range: .init(start: 300, end: 600), visual: scene),
                                .init(id: UUID(), range: .init(start: 600, end: 900), visual: card),
                             ], editions: [
                                .init(language: .vi, script: [.init(id: secondLineID, text: secondFact.vi, factID: secondFactID)]),
                                .init(language: .en, script: [.init(id: secondLineID, text: secondFact.en, factID: secondFactID),
                                                             .init(id: unpairedLineID, text: briefFact.en, factID: briefFactID)]),
                             ])
        let root = Revision(id: UUID(), parentID: nil, snapshot: .init(episodes: [], canonRevisionID: oldCanon.id))
        let old = first.record(revisionID: UUID())
        let latest = second.record(revisionID: UUID())
        let addedFirst = Revision(id: old.reference.revisionID, parentID: root.id,
                                  snapshot: .init(episodes: [old.reference], canonRevisionID: oldCanon.id, assetDigests: old.assetDigests))
        let head = Revision(id: latest.reference.revisionID, parentID: addedFirst.id,
                            snapshot: .init(episodes: [old.reference, latest.reference], canonRevisionID: currentCanon.id,
                                            assetDigests: (old.assetDigests + latest.assetDigests + [pinned.digest]).sorted()))
        let graph = PackageGraph(project: Project(id: UUID(), headRevisionID: head.id, episodeIDs: [firstID, secondID]),
                                 revisions: [root, addedFirst, head], episodes: [old, latest],
                                 canonRevisionIDs: [oldCanon.id, currentCanon.id], assets: [other, pending, pinned])
        package = ProjectPackage(graph: graph, media: [pending.digest: pink, other.digest: green, pinned.digest: blue],
                                 episodes: [old.reference: first, latest.reference: second], canon: [oldCanon, currentCanon])
    }

    func candidate(style: SceneStyle = .flat, photoDigest: String? = nil, lineID: UUID? = nil) -> SceneV1 {
        Self.scene(style: style, photoDigest: photoDigest ?? pendingPhoto.digest, lineID: lineID ?? secondLineID)
    }

    private static func scene(style: SceneStyle, photoDigest: String, lineID: UUID) -> SceneV1 {
        .init(style: style, lowres: style == .pixel ? [108, 192] : nil, nodes: [
            .init(id: "photo", kind: .image, x: 0.25, y: 0.25, w: 0.5, h: 0.5, assetDigest: photoDigest, fit: .contain),
            .init(id: "line", kind: .text, x: 0.5, y: 0.85, slot: .line(lineID.uuidString), size: 0.05, color: "#FFFFFF"),
        ])
    }

    /// Writes only synthetic data to a disposable directory; never links the app writer.
    func withSavedPackage(snapshot: ProjectPackage? = nil, _ test: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let url = root.appending(path: "Fixture.camstudio")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let snapshot = snapshot ?? package
        let encoder = JSONEncoder()
        func put(_ data: Data, at path: String) throws {
            let target = url.appending(path: path)
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: target)
        }
        try put(encoder.encode(snapshot.graph.project), at: "manifest.json")
        try put(encoder.encode(snapshot.graph.assets), at: "assets/manifest.json")
        for revision in snapshot.graph.revisions {
            try put(encoder.encode(revision), at: ProjectPackageReader.revisionPath(revision.id))
        }
        for canon in snapshot.canon {
            try put(encoder.encode(canon), at: ProjectPackageReader.canonPath(canon.id))
        }
        for (reference, episode) in snapshot.episodes {
            try put(episode.encodePackageJSON(using: encoder, maxBytes: ProjectPackageReader.jsonLimit),
                    at: ProjectPackageReader.episodePath(reference))
        }
        for asset in snapshot.graph.assets {
            try put(try #require(snapshot.media[asset.digest]), at: asset.relativePath())
        }
        try test(url)
    }
}
