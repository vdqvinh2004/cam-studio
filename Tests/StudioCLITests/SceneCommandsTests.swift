import Darwin
import Foundation
import StudioCLI
import StudioCore
import StudioProject
import Testing

struct CommandFixture {
    let package: ProjectPackage
    let episodeID = UUID()
    let shotID = UUID()
    let lineID = UUID()
    let factID = UUID()
    let sceneShotID = UUID()
    let pendingPhoto: Asset

    init() throws {
        let pinkBytes = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC"))
        let greenBytes = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNg+M8AAAICAQB7CYF4AAAAAElFTkSuQmCC"))
        func photo(_ bytes: Data, use: Asset.ExportUse) -> Asset {
            Asset(digest: Asset.sha256(of: bytes), kind: .photo, format: .png,
                  provenance: .init(origin: .userImport, source: "Hidden synthetic source", rights: "Synthetic fixture"),
                  exportUse: use)
        }
        let pending = photo(pinkBytes, use: .unknown)
        let cleared = photo(greenBytes, use: .cleared)
        pendingPhoto = pending

        func approved(_ value: CanonValue) -> CanonFact {
            .init(id: UUID(), version: 1, status: .approved, value: value, source: "Hidden synthetic canon source")
        }
        func canonFact(_ id: UUID, _ text: LocalizedText) -> CanonFact {
            .init(id: id, version: 1, status: .approved, value: .productClaim(key: "fixture", text: text),
                  source: "Hidden synthetic canon source")
        }
        let claim = LocalizedText(en: "Fixture claim", vi: "Thông tin cố định")
        let fact = ProductFact(id: factID, text: claim)
        let canon = CanonRevision(id: UUID(), facts: [
            canonFact(factID, claim),
            approved(.visualReference(assetDigest: cleared.digest)),
        ])
        let card = ShotVisual(template: .productCard, palette: .neutral, layers: [.productName])
        let still = ShotVisual(template: .photoMotion, palette: .neutral,
                               layers: [.photo(.init(assetDigest: cleared.digest, illustrative: false))])
        let sceneVisual = ShotVisual(template: .scene, palette: .warm, layers: [
            .scene(SceneV1(style: .flat, nodes: [
                .init(id: "photo", kind: .image, x: 0.25, y: 0.25, w: 0.5, h: 0.5,
                      assetDigest: pending.digest, fit: .contain),
                .init(id: "line", kind: .text, x: 0.5, y: 0.85,
                      slot: .line(lineID.uuidString), size: 0.05, color: "#FFFFFF"),
            ])),
        ], grade: .brighter)
        let episode = Episode(
            id: episodeID,
            brief: .init(text: "Hidden brief", productName: "Fixture Product", facts: [fact]),
            canonRevisionID: canon.id,
            shots: [
                .init(id: shotID, range: .init(start: 0, end: 300), visual: still),
                .init(id: sceneShotID, range: .init(start: 300, end: 600), visual: sceneVisual),
                .init(id: UUID(), range: .init(start: 600, end: 900), visual: card),
            ],
            editions: [
                .init(language: .en, script: [.init(id: lineID, text: claim.en, factID: factID)]),
                .init(language: .vi, script: [.init(id: lineID, text: claim.vi, factID: factID)]),
            ])
        let root = Revision(id: UUID(), parentID: nil, snapshot: .init(episodes: [], canonRevisionID: canon.id))
        let record = episode.record(revisionID: UUID())
        let head = Revision(id: record.reference.revisionID, parentID: root.id,
                            snapshot: .init(episodes: [record.reference], canonRevisionID: canon.id,
                                            assetDigests: [pending.digest, cleared.digest].sorted()))
        let graph = PackageGraph(project: Project(id: UUID(), headRevisionID: head.id, episodeIDs: [episodeID]),
                                 revisions: [root, head], episodes: [record],
                                 canonRevisionIDs: [canon.id], assets: [pending, cleared])
        package = ProjectPackage(graph: graph,
                                 media: [pending.digest: pinkBytes, cleared.digest: greenBytes],
                                 episodes: [record.reference: episode], canon: [canon])
    }

    func candidate(style: SceneStyle = .flat) -> SceneV1 {
        .init(style: style, nodes: [
            .init(id: "photo", kind: .image, x: 0.25, y: 0.25, w: 0.5, h: 0.5,
                  assetDigest: pendingPhoto.digest, fit: .contain),
            .init(id: "line", kind: .text, x: 0.5, y: 0.85,
                  slot: .line(lineID.uuidString), size: 0.05, color: "#FFFFFF"),
        ])
    }

    func candidateWithGhost() -> SceneV1 {
        let base = candidate()
        return .init(style: base.style, palette: base.palette, background: base.background,
                     lowres: base.lowres, nodes: base.nodes + [
                        .init(id: "ghost", kind: .rect, x: 2, y: 2, w: 0.5, h: 0.5, fill: "#FFFFFF"),
                     ], camera: base.camera, effects: base.effects)
    }

    func withSavedPackage(_ test: (URL) throws -> Void) throws {
        let root = URL(fileURLWithPath: "/private/tmp", isDirectory: true)
            .appending(path: "SceneCommands-\(UUID().uuidString)", directoryHint: .isDirectory)
        let url = root.appending(path: "Fixture.camstudio")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        try writeSavedPackage(to: url)
        try test(url)
    }

    func writeSavedPackage(to url: URL) throws {
        let encoder = JSONEncoder()
        func put(_ data: Data, at path: String) throws {
            let target = url.appending(path: path)
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: target)
        }
        try put(encoder.encode(package.graph.project), at: "manifest.json")
        try put(encoder.encode(package.graph.assets), at: "assets/manifest.json")
        for revision in package.graph.revisions {
            try put(encoder.encode(revision), at: ProjectPackageReader.revisionPath(revision.id))
        }
        for canon in package.canon {
            try put(encoder.encode(canon), at: ProjectPackageReader.canonPath(canon.id))
        }
        for (reference, episode) in package.episodes {
            try put(episode.encodePackageJSON(using: encoder, maxBytes: ProjectPackageReader.jsonLimit),
                    at: ProjectPackageReader.episodePath(reference))
        }
        for asset in package.graph.assets {
            try put(try #require(package.media[asset.digest]), at: asset.relativePath())
        }
    }
}

private func writeTemporaryJSON(_ data: Data, in root: URL, name: String = "candidate.json") throws -> URL {
    let url = root.appending(path: name)
    try data.write(to: url)
    return url
}

/// Adds JSON whitespace outside strings without changing numbers or keys.
private func reformattedJSON(_ data: Data) -> Data {
    var result = Data()
    var inString = false
    var escaped = false
    for byte in data {
        if inString {
            result.append(byte)
            if escaped { escaped = false }
            else if byte == 0x5C { escaped = true }
            else if byte == 0x22 { inString = false }
            continue
        }
        switch byte {
        case 0x22:
            inString = true
            result.append(byte)
        case 0x3A, 0x2C:
            result.append(byte)
            result.append(0x20)
        case 0x7B, 0x5B:
            result.append(byte)
            result.append(0x0A)
        default:
            result.append(byte)
        }
    }
    result.append(0x0A)
    return result
}

private func withReadDescriptor(_ data: Data, _ body: (Int32) throws -> Void) throws {
    let url = URL(fileURLWithPath: "/private/tmp", isDirectory: true)
        .appending(path: "SceneCommands-stdin-\(UUID().uuidString).json")
    try data.write(to: url)
    defer { try? FileManager.default.removeItem(at: url) }
    let descriptor = open(url.path, O_RDONLY | O_CLOEXEC)
    try #require(descriptor >= 0)
    defer { close(descriptor) }
    try body(descriptor)
}

private func jsonObject(_ envelope: Envelope) throws -> [String: Any] {
    try #require(JSONSerialization.jsonObject(with: envelope.encoded()) as? [String: Any])
}

private func resultObject(_ envelope: Envelope) throws -> [String: Any] {
    #expect(envelope.ok)
    #expect(envelope.exit == 0)
    let object = try jsonObject(envelope)
    #expect(object["schema"] as? String == "camstudio.v1")
    #expect(object["ok"] as? Bool == true)
    #expect(object["error"] == nil)
    return try #require(object["result"] as? [String: Any])
}

private func errorObject(_ envelope: Envelope) throws -> [String: Any] {
    #expect(!envelope.ok)
    let object = try jsonObject(envelope)
    #expect(object["schema"] as? String == "camstudio.v1")
    #expect(object["ok"] as? Bool == false)
    #expect(object["result"] == nil)
    return try #require(object["error"] as? [String: Any])
}

@Suite struct SceneCommandsTests {
    @Test func validateFileAndStdinParityUsesSavedTargetAndCanonicalDigest() throws {
        let fixture = try CommandFixture()
        try fixture.withSavedPackage { url in
            let canonical = try SceneV1.decode(fixture.candidate().canonicalBytes).canonicalBytes
            let pretty = reformattedJSON(canonical)
            let input = try writeTemporaryJSON(pretty, in: url.deletingLastPathComponent())
            let arguments = ["--episode", fixture.episodeID.uuidString, "--shot", fixture.sceneShotID.uuidString]
            let fromFile = SceneCommands.validate(
                [url.path] + arguments + ["--scene", input.path],
                releasedStyles: [.flat])
            let result = try resultObject(fromFile)
            #expect(result["sceneDigest"] as? String == Asset.sha256(of: canonical))
            let validation = try #require(result["validation"] as? [String: Any])
            #expect(Set(validation.keys) == ["issues"])
            #expect((validation["issues"] as? [Any])?.isEmpty == true)
            #expect(result["findings"] == nil)

            try withReadDescriptor(canonical) { descriptor in
                let fromStdin = SceneCommands.validate(
                    [url.path] + arguments + ["--scene", "-"],
                    releasedStyles: [.flat], stdin: descriptor)
                #expect(fromStdin.encoded() == fromFile.encoded())
            }
        }
    }

    @Test func lintReturnsAdvisoryFindingsWithSameDigestAndValidation() throws {
        let fixture = try CommandFixture()
        try fixture.withSavedPackage { url in
            let canonical = try SceneV1.decode(fixture.candidateWithGhost().canonicalBytes).canonicalBytes
            let input = try writeTemporaryJSON(canonical, in: url.deletingLastPathComponent())
            let arguments = [url.path, "--episode", fixture.episodeID.uuidString,
                             "--shot", fixture.sceneShotID.uuidString]
            let envelope = SceneCommands.lint(arguments + ["--scene", input.path],
                                              releasedStyles: [.flat])
            let result = try resultObject(envelope)
            #expect(result["sceneDigest"] as? String == Asset.sha256(of: canonical))
            let validation = try #require(result["validation"] as? [String: Any])
            #expect((validation["issues"] as? [Any])?.isEmpty == true)
            let findings = try #require(result["findings"] as? [[String: Any]])
            #expect(!findings.isEmpty)
            let ghost = try #require(findings.first { $0["kind"] as? String == "offCanvas" && $0["nodeID"] as? String == "ghost" })
            #expect(ghost["source"] as? String == "lint")
            let text = try #require(ghost["text"] as? [String: String])
            #expect(Set(text.keys) == ["en", "vi"])
            #expect(!(text["en"] ?? "").isEmpty && !(text["vi"] ?? "").isEmpty)

            try withReadDescriptor(canonical) { descriptor in
                let fromStdin = SceneCommands.lint(arguments + ["--scene", "-"],
                                                   releasedStyles: [.flat], stdin: descriptor)
                #expect(fromStdin.encoded() == envelope.encoded())
            }
        }
    }

    @Test func refusesInvalidSceneWithBoundedSanitizedIssues() throws {
        let fixture = try CommandFixture()
        try fixture.withSavedPackage { url in
            let root = url.deletingLastPathComponent()
            let badRef = fixture.candidate().canonicalBytes
            let badText = try #require(String(data: badRef, encoding: .utf8))
            let badData = badText.replacingOccurrences(of: fixture.pendingPhoto.digest, with: String(repeating: "0", count: 64))
            let badInput = try writeTemporaryJSON(Data(badData.utf8), in: root, name: "bad.json")
            let arguments = [url.path, "--episode", fixture.episodeID.uuidString,
                             "--shot", fixture.sceneShotID.uuidString, "--scene", badInput.path]
            for envelope in [
                SceneCommands.validate(arguments, releasedStyles: [.flat]),
                SceneCommands.lint(arguments, releasedStyles: [.flat]),
            ] {
                let error = try errorObject(envelope)
                #expect(error["code"] as? String == "invalidScene")
                #expect(error["exit"] as? Int == 3)
                #expect(envelope.exit == 3)
                let issues = try #require(error["issues"] as? [[String: Any]])
                #expect(issues.contains {
                    $0["path"] as? String == "$.nodes[0].assetDigest" && $0["rule"] as? String == "badReference"
                })
            }

            let secret = Data(##"{"version":1,"style":"flat","nodes":[{"id":"a","kind":"rect","x":0,"y":0,"w":1,"h":1,"fill":"#FFFFFF","secretKey":"do-not-echo"}]}"##.utf8)
            let secretInput = try writeTemporaryJSON(secret, in: root, name: "secret.json")
            let secretEnvelope = SceneCommands.validate(
                [url.path, "--episode", fixture.episodeID.uuidString, "--shot", fixture.sceneShotID.uuidString,
                 "--scene", secretInput.path],
                releasedStyles: [.flat])
            let text = String(decoding: secretEnvelope.encoded(), as: UTF8.self)
            #expect(!text.contains("secretKey") && !text.contains("do-not-echo"))
            let secretError = try errorObject(secretEnvelope)
            #expect(secretError["code"] as? String == "invalidScene")
            let issues = try #require(secretError["issues"] as? [[String: Any]])
            #expect(issues.contains { $0["rule"] as? String == "unknownKey" && $0["path"] as? String == "$.nodes[0]" })
        }
    }

    @Test func heldBackStyleIsStyleUnavailable() throws {
        let fixture = try CommandFixture()
        try fixture.withSavedPackage { url in
            let input = try writeTemporaryJSON(fixture.candidate(style: .motion).canonicalBytes,
                                               in: url.deletingLastPathComponent())
            let arguments = [url.path, "--episode", fixture.episodeID.uuidString,
                             "--shot", fixture.sceneShotID.uuidString, "--scene", input.path]
            let releasedOnlyFlat = SceneCommands.validate(arguments, releasedStyles: [.flat])
            let error = try errorObject(releasedOnlyFlat)
            #expect(error["code"] as? String == "styleUnavailable")
            #expect(error["exit"] as? Int == 5)
            #expect(releasedOnlyFlat.exit == 5)
            let issues = try #require(error["issues"] as? [[String: Any]])
            #expect(issues.contains { $0["rule"] as? String == "styleNotReleased" && $0["path"] as? String == "$.style" })

            let emptyCatalog = SceneCommands.lint(arguments)
            #expect(try errorObject(emptyCatalog)["code"] as? String == "styleUnavailable")
        }
    }

    @Test func mapsOversizedInputAndPackageTargetFailures() throws {
        let fixture = try CommandFixture()
        try fixture.withSavedPackage { url in
            let root = url.deletingLastPathComponent()
            let oversized = try writeTemporaryJSON(Data(repeating: 0x20, count: CLIPath.maximumSceneBytes + 1),
                                                    in: root, name: "oversized.json")
            let oversizedEnvelope = SceneCommands.validate(
                [url.path, "--episode", fixture.episodeID.uuidString, "--shot", fixture.sceneShotID.uuidString,
                 "--scene", oversized.path],
                releasedStyles: [.flat])
            let oversizedError = try errorObject(oversizedEnvelope)
            #expect(oversizedError["code"] as? String == "invalidScene")
            #expect(oversizedError["exit"] as? Int == 3)
            let issues = try #require(oversizedError["issues"] as? [[String: Any]])
            #expect(issues.contains { $0["rule"] as? String == "sceneTooLarge" && $0["path"] as? String == "$.nodes" })

            let valid = try writeTemporaryJSON(fixture.candidate().canonicalBytes, in: root, name: "valid.json")
            let missingShot = SceneCommands.lint(
                [url.path, "--episode", fixture.episodeID.uuidString, "--shot", UUID().uuidString,
                 "--scene", valid.path],
                releasedStyles: [.flat])
            #expect(try errorObject(missingShot)["code"] as? String == "missingShot")
            #expect(missingShot.exit == 5)

            let missingEpisode = SceneCommands.validate(
                [url.path, "--episode", UUID().uuidString, "--shot", fixture.sceneShotID.uuidString,
                 "--scene", valid.path],
                releasedStyles: [.flat])
            #expect(try errorObject(missingEpisode)["code"] as? String == "missingEpisode")
            #expect(missingEpisode.exit == 5)

            let link = root.appending(path: "Link.camstudio")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
            let linked = SceneCommands.validate(
                [link.path, "--episode", fixture.episodeID.uuidString, "--shot", fixture.sceneShotID.uuidString,
                 "--scene", valid.path],
                releasedStyles: [.flat])
            let linkedError = try errorObject(linked)
            #expect(linkedError["code"] as? String == "unsafePath")
            #expect(linked.exit == 2)

            try Data("{".utf8).write(to: url.appending(path: "manifest.json"))
            let corrupt = SceneCommands.validate(
                [url.path, "--episode", fixture.episodeID.uuidString, "--shot", fixture.sceneShotID.uuidString,
                 "--scene", valid.path],
                releasedStyles: [.flat])
            #expect(try errorObject(corrupt)["code"] as? String == "invalidPackage")
            #expect(corrupt.exit == 5)
        }
    }

    @Test func malformedArgumentsUseExitTwo() throws {
        let fixture = try CommandFixture()
        try fixture.withSavedPackage { url in
            let valid = try writeTemporaryJSON(fixture.candidate().canonicalBytes,
                                               in: url.deletingLastPathComponent(), name: "valid.json")
            let missingFlag = SceneCommands.validate([url.path, "--episode", fixture.episodeID.uuidString,
                                                      "--scene", valid.path], releasedStyles: [.flat])
            let missingFlagError = try errorObject(missingFlag)
            #expect(missingFlagError["code"] as? String == "usage")
            #expect(missingFlag.exit == 2)

            let unknownFlag = SceneCommands.lint([url.path, "--episode", fixture.episodeID.uuidString,
                                                  "--shot", fixture.sceneShotID.uuidString,
                                                  "--scene", valid.path, "--strict"], releasedStyles: [.flat])
            let unknownFlagError = try errorObject(unknownFlag)
            #expect(unknownFlagError["code"] as? String == "usage")
            #expect(unknownFlag.exit == 2)

            let badUUID = SceneCommands.validate([url.path, "--episode", "not-a-uuid",
                                                  "--shot", fixture.sceneShotID.uuidString,
                                                  "--scene", valid.path], releasedStyles: [.flat])
            let badUUIDError = try errorObject(badUUID)
            #expect(badUUIDError["code"] as? String == "invalidInput")
            #expect(badUUID.exit == 2)

            let missingValue = SceneCommands.lint([url.path, "--episode", fixture.episodeID.uuidString,
                                                   "--shot", fixture.sceneShotID.uuidString, "--scene"],
                                                  releasedStyles: [.flat])
            let missingValueError = try errorObject(missingValue)
            #expect(missingValueError["code"] as? String == "invalidInput")
            #expect(missingValue.exit == 2)
        }
    }
}
