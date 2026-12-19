import CoreGraphics
import Foundation
import ImageIO
import StudioCLI
import StudioCore
import StudioProject
import Testing

private struct PreviewFixture {
    let episodeID = UUID()
    let projectID = UUID()
    let cardShotID = UUID()
    let sceneShotID = UUID()
    let thirdShotID = UUID()
    let factID = UUID()
    let lineID = UUID()
    let canonID = UUID()
    let baseRevisionID = UUID()
    let saveToken = UUID()
    let acceptedScene: SceneV1
    let candidateScene: SceneV1
    let motionScene: SceneV1
    let package: ProjectPackage
    let sceneRange: FrameRange

    init(languages: [EditionLanguage] = [.en, .vi],
         sceneRange: FrameRange = .init(start: 300, end: 400)) throws {
        self.sceneRange = sceneRange
        let fact = LocalizedText(en: "Next level", vi: "Đẳng cấp mới")
        let scene = Self.scene(style: .flat, fill: "#102030", factID: factID)
        acceptedScene = scene
        candidateScene = Self.scene(style: .flat, fill: "#203040", factID: factID)
        motionScene = Self.scene(style: .motion, fill: "#203040", factID: factID)
        let brief = ProductBrief(text: "Synthetic product brief", productName: "Preview Product",
                                 facts: [ProductFact(id: factID, text: fact)])
        let card = ShotVisual(template: .productCard, palette: .neutral, layers: [.productName])
        let acceptedVisual = ShotVisual(template: .scene, palette: .warm, layers: [.scene(scene)],
                                        keyframes: [], grade: .brighter)
        let line = lineID
        let claim = factID
        let editions = languages.map { language in
            CutEdition(language: language, script: [ScriptLine(id: line, text: fact[language], factID: claim)])
        }
        let first = Shot(id: cardShotID, range: .init(start: 0, end: sceneRange.start), visual: card)
        let second = Shot(id: sceneShotID, range: sceneRange, visual: acceptedVisual)
        let third = Shot(id: thirdShotID, range: .init(start: sceneRange.end, end: Episode.frameCount), visual: card)
        let episode = Episode(id: episodeID, brief: brief, canonRevisionID: canonID,
                              shots: [first, second, third], editions: editions)
        let canon = CanonRevision(id: canonID, facts: [])
        let record = episode.record(revisionID: baseRevisionID)
        let revision = Revision(id: baseRevisionID, parentID: nil,
                                snapshot: .init(episodes: [record.reference], canonRevisionID: canonID, assetDigests: []))
        let project = Project(id: projectID, headRevisionID: baseRevisionID, saveToken: saveToken,
                              episodeIDs: [episodeID])
        let graph = PackageGraph(project: project, revisions: [revision], episodes: [record],
                                 canonRevisionIDs: [canonID], assets: [])
        package = ProjectPackage(graph: graph, media: [:], episodes: [record.reference: episode], canon: [canon])
    }

    private static func scene(style: SceneStyle, fill: String, factID: UUID) -> SceneV1 {
        SceneV1(style: style, nodes: [
            SceneNode(id: "backdrop", kind: .rect, x: 0, y: 386 / 1920, w: 1, h: 0.2, fill: fill),
            SceneNode(id: "title", kind: .text, x: 0.5, y: 0.5, slot: .fact(factID.uuidString),
                      size: 0.08, color: "#FFFFFF", align: .center),
        ])
    }

    func withSavedPackage(_ test: (URL) throws -> Void) throws {
        let root = URL(fileURLWithPath: "/private/tmp", isDirectory: true)
            .appending(path: "PreviewCommand-\(UUID().uuidString)", directoryHint: .isDirectory)
        let url = root.appending(path: "Fixture.camstudio", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        func put(_ data: Data, at path: String) throws {
            let target = url.appending(path: path)
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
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
        try test(url)
    }
}

private func invoke(_ arguments: [String], releasedStyles: Set<SceneStyle> = []) -> (json: [String: Any], exit: Int32) {
    let output = PreviewCommand.run(arguments: arguments, releasedStyles: releasedStyles).output()
    guard let json = try? JSONSerialization.jsonObject(with: output.data) as? [String: Any] else {
        fatalError("Envelope did not encode one JSON object")
    }
    return (json, output.exit)
}

private func previewResult(_ arguments: [String], releasedStyles: Set<SceneStyle> = []) throws -> [String: Any] {
    let result = invoke(arguments, releasedStyles: releasedStyles)
    #expect(result.exit == 0)
    #expect(result.json["ok"] as? Bool == true)
    return try #require(result.json["result"] as? [String: Any])
}

private func expectFailure(_ arguments: [String], code: String, exit: Int32,
                           releasedStyles: Set<SceneStyle> = []) throws {
    let result = invoke(arguments, releasedStyles: releasedStyles)
    #expect(result.exit == exit)
    #expect(result.json["ok"] as? Bool == false)
    let error = try #require(result.json["error"] as? [String: Any])
    #expect(error["code"] as? String == code)
    #expect(error["exit"] as? Int == Int(exit))
}

private func packageSnapshot(_ url: URL) throws -> [String: Data] {
    var snapshot: [String: Data] = [:]
    let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey])
    while let entry = enumerator?.nextObject() as? URL {
        let relative = String(entry.path.dropFirst(url.path.count + 1))
        let values = try entry.resourceValues(forKeys: [.isRegularFileKey])
        if values.isRegularFile == true {
            snapshot[relative] = try Data(contentsOf: entry)
        } else {
            snapshot[relative + "/"] = Data()
        }
    }
    return snapshot
}

private func pngDimensions(_ data: Data) throws -> (width: Int, height: Int) {
    let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
    let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    return (image.width, image.height)
}

private func makeOutputDirectory(near packageURL: URL) throws -> URL {
    let root = packageURL.deletingLastPathComponent()
    let out = root.appending(path: "out", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: false,
                                            attributes: [.posixPermissions: 0o700])
    return out
}

private func writeCandidate(_ fixture: PreviewFixture, _ scene: SceneV1, beside packageURL: URL) throws -> URL {
    let url = packageURL.deletingLastPathComponent().appending(path: "candidate.json")
    try scene.canonicalBytes.write(to: url)
    return url
}

private func previewArguments(package: URL, fixture: PreviewFixture, shot: UUID, out: URL,
                              language: String, scene: URL? = nil, time: String? = nil) -> [String] {
    var arguments = [package.path,
                     "--episode", fixture.episodeID.uuidString,
                     "--shot", shot.uuidString,
                     "--out", out.path,
                     "--language", language]
    if let scene { arguments += ["--scene", scene.path] }
    if let time { arguments += ["--time", time] }
    return arguments
}

@Suite struct PreviewCommandTests {
    @Test("candidate preview writes EN and VI PNGs with digest, frame, target and no package changes")
    func candidatePreviewAndLanguage() throws {
        let fixture = try PreviewFixture()
        try fixture.withSavedPackage { packageURL in
            let before = try packageSnapshot(packageURL)
            let outDir = try makeOutputDirectory(near: packageURL)
            let candidate = try writeCandidate(fixture, fixture.candidateScene, beside: packageURL)

            let enOut = outDir.appending(path: "preview-en.png")
            let en = try previewResult(previewArguments(package: packageURL, fixture: fixture, shot: fixture.sceneShotID,
                                                        out: enOut, language: "en", scene: candidate),
                                       releasedStyles: [.flat])
            let expectedDefaultFrame = Int((0.5 * Double(fixture.sceneRange.end - fixture.sceneRange.start - 1)).rounded())
            #expect(en["language"] as? String == "en")
            #expect(en["time"] as? Double == 0.5)
            #expect(en["frame"] as? Int == expectedDefaultFrame)
            #expect(en["width"] as? Int == 1080)
            #expect(en["height"] as? Int == 1920)
            let enPath = try #require(en["path"] as? String)
            #expect(enPath == enOut.path)
            #expect(enPath.hasPrefix("/"))
            let enBytes = try Data(contentsOf: URL(fileURLWithPath: enPath))
            #expect(en["sha256"] as? String == Asset.sha256(of: enBytes))
            let enSize = try pngDimensions(enBytes)
            #expect(enSize.width == 1080 && enSize.height == 1920)

            let viOut = outDir.appending(path: "preview-vi.png")
            let vi = try previewResult(previewArguments(package: packageURL, fixture: fixture, shot: fixture.sceneShotID,
                                                        out: viOut, language: "vi", scene: candidate, time: "0.25"),
                                       releasedStyles: [.flat])
            let expectedQuarterFrame = Int((0.25 * Double(fixture.sceneRange.end - fixture.sceneRange.start - 1)).rounded())
            #expect(vi["language"] as? String == "vi")
            #expect(vi["time"] as? Double == 0.25)
            #expect(vi["frame"] as? Int == expectedQuarterFrame)
            #expect(vi["width"] as? Int == 1080)
            #expect(vi["height"] as? Int == 1920)
            let viPath = try #require(vi["path"] as? String)
            #expect(viPath == viOut.path)
            let viBytes = try Data(contentsOf: URL(fileURLWithPath: viPath))
            #expect(vi["sha256"] as? String == Asset.sha256(of: viBytes))
            let viSize = try pngDimensions(viBytes)
            #expect(viSize.width == 1080 && viSize.height == 1920)
            #expect(en["sha256"] as? String != vi["sha256"] as? String)

            let target = try #require(en["target"] as? [String: Any])
            #expect(target["projectID"] as? String == fixture.projectID.uuidString)
            #expect(target["episodeID"] as? String == fixture.episodeID.uuidString)
            #expect(target["shotID"] as? String == fixture.sceneShotID.uuidString)
            #expect(target["baseRevisionID"] as? String == fixture.baseRevisionID.uuidString)
            #expect(target["saveToken"] as? String == fixture.saveToken.uuidString)

            #expect(try packageSnapshot(packageURL) == before)
            #expect(try FileManager.default.contentsOfDirectory(atPath: outDir.path).sorted()
                    == ["preview-en.png", "preview-vi.png"])
        }
    }

    @Test("accepted preview works with no released styles, preserves grade and refuses non-scene shots")
    func acceptedPreviewAndNoAcceptedScene() throws {
        let fixture = try PreviewFixture()
        try fixture.withSavedPackage { packageURL in
            let before = try packageSnapshot(packageURL)
            let outDir = try makeOutputDirectory(near: packageURL)
            let out = outDir.appending(path: "accepted.png")
            let result = try previewResult(previewArguments(package: packageURL, fixture: fixture, shot: fixture.sceneShotID,
                                                            out: out, language: "en", time: "1"),
                                           releasedStyles: [])
            let count = fixture.sceneRange.end - fixture.sceneRange.start
            #expect(result["frame"] as? Int == count - 1)
            #expect(result["time"] as? Double == 1)
            #expect(result["language"] as? String == "en")
            #expect(result["width"] as? Int == 1080)
            #expect(result["height"] as? Int == 1920)
            let target = try #require(result["target"] as? [String: Any])
            #expect(target["shotID"] as? String == fixture.sceneShotID.uuidString)
            let path = try #require(result["path"] as? String)
            let bytes = try Data(contentsOf: URL(fileURLWithPath: path))
            #expect(result["sha256"] as? String == Asset.sha256(of: bytes))
            #expect(try pngDimensions(bytes).width == 1080)

            let cardOut = outDir.appending(path: "card.png")
            try expectFailure(previewArguments(package: packageURL, fixture: fixture, shot: fixture.cardShotID,
                                               out: cardOut, language: "en"),
                              code: "noAcceptedScene", exit: 5)
            #expect(!FileManager.default.fileExists(atPath: cardOut.path))
            #expect(try packageSnapshot(packageURL) == before)
            #expect(try FileManager.default.contentsOfDirectory(atPath: outDir.path) == ["accepted.png"])
        }
    }

    @Test("invalid candidate and held-back style refuse before writing")
    func candidateRefusals() throws {
        let fixture = try PreviewFixture()
        try fixture.withSavedPackage { packageURL in
            let before = try packageSnapshot(packageURL)
            let outDir = try makeOutputDirectory(near: packageURL)
            let out = outDir.appending(path: "refused.png")
            let invalid = packageURL.deletingLastPathComponent().appending(path: "invalid.json")
            try Data(#"{"version":1,"style":"flat","nodes":[]}"#.utf8).write(to: invalid)
            let refusal = invoke(previewArguments(package: packageURL, fixture: fixture, shot: fixture.sceneShotID,
                                                      out: out, language: "en", scene: invalid),
                                     releasedStyles: [.flat])
            #expect(refusal.exit == 3)
            let error = try #require(refusal.json["error"] as? [String: Any])
            #expect(error["code"] as? String == "invalidScene")
            let issues = try #require(error["issues"] as? [[String: Any]])
            #expect(!issues.isEmpty)
            #expect(issues.allSatisfy { $0["path"] is String && $0["rule"] is String })
            #expect(!FileManager.default.fileExists(atPath: out.path))

            let motion = try writeCandidate(fixture, fixture.motionScene, beside: packageURL)
            try expectFailure(previewArguments(package: packageURL, fixture: fixture, shot: fixture.sceneShotID,
                                               out: out, language: "en", scene: motion),
                              code: "styleUnavailable", exit: 5, releasedStyles: [.flat])
            #expect(!FileManager.default.fileExists(atPath: out.path))

            let flat = try writeCandidate(fixture, fixture.candidateScene, beside: packageURL)
            try expectFailure(previewArguments(package: packageURL, fixture: fixture, shot: fixture.sceneShotID,
                                               out: out, language: "en", scene: flat),
                              code: "styleUnavailable", exit: 5, releasedStyles: [])
            #expect(!FileManager.default.fileExists(atPath: out.path))

            let oversized = packageURL.deletingLastPathComponent().appending(path: "oversized.json")
            try Data(repeating: 0x20, count: 128 * 1024 + 1).write(to: oversized)
            try expectFailure(previewArguments(package: packageURL, fixture: fixture, shot: fixture.sceneShotID,
                                               out: out, language: "en", scene: oversized),
                              code: "invalidScene", exit: 3, releasedStyles: [.flat])
            #expect(!FileManager.default.fileExists(atPath: out.path))
            #expect(try packageSnapshot(packageURL) == before)
            #expect(try FileManager.default.contentsOfDirectory(atPath: outDir.path).isEmpty)
        }
    }

    @Test("publication refuses existing targets, package destinations and unsafe package paths")
    func guardedPublicationAndPackagePaths() throws {
        let fixture = try PreviewFixture()
        try fixture.withSavedPackage { packageURL in
            let before = try packageSnapshot(packageURL)
            let outDir = try makeOutputDirectory(near: packageURL)
            let out = outDir.appending(path: "existing.png")
            try Data("prior".utf8).write(to: out)
            try expectFailure(previewArguments(package: packageURL, fixture: fixture, shot: fixture.sceneShotID,
                                               out: out, language: "en"),
                              code: "destinationExists", exit: 5, releasedStyles: [])
            #expect(try Data(contentsOf: out) == Data("prior".utf8))

            let inside = packageURL.appending(path: "preview.png")
            try expectFailure(previewArguments(package: packageURL, fixture: fixture, shot: fixture.sceneShotID,
                                               out: inside, language: "en"),
                              code: "unsafePath", exit: 2, releasedStyles: [])
            #expect(try packageSnapshot(packageURL) == before)

            let nonPNG = outDir.appending(path: "preview.jpg")
            try expectFailure(previewArguments(package: packageURL, fixture: fixture, shot: fixture.sceneShotID,
                                               out: nonPNG, language: "en"),
                              code: "invalidInput", exit: 2, releasedStyles: [])
            #expect(!FileManager.default.fileExists(atPath: nonPNG.path))

            let sceneLink = packageURL.deletingLastPathComponent().appending(path: "scene-link.json")
            let flat = try writeCandidate(fixture, fixture.candidateScene, beside: packageURL)
            try FileManager.default.createSymbolicLink(at: sceneLink, withDestinationURL: flat)
            try expectFailure(previewArguments(package: packageURL, fixture: fixture, shot: fixture.sceneShotID,
                                               out: outDir.appending(path: "link.png"), language: "en", scene: sceneLink),
                              code: "unsafePath", exit: 2, releasedStyles: [.flat])

            let packageLink = packageURL.deletingLastPathComponent().appending(path: "Linked.camstudio")
            try FileManager.default.createSymbolicLink(at: packageLink, withDestinationURL: packageURL)
            try expectFailure(previewArguments(package: packageLink, fixture: fixture, shot: fixture.sceneShotID,
                                               out: outDir.appending(path: "linked.png"), language: "en"),
                              code: "unsafePath", exit: 2, releasedStyles: [])
            let root = packageURL.deletingLastPathComponent()
            let alias = root.appending(path: "alias", directoryHint: .isDirectory)
            try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: root)
            try expectFailure(previewArguments(package: alias.appending(path: "Fixture.camstudio", directoryHint: .isDirectory),
                                               fixture: fixture, shot: fixture.sceneShotID,
                                               out: outDir.appending(path: "alias.png"), language: "en"),
                              code: "unsafePath", exit: 2, releasedStyles: [])
            #expect(try packageSnapshot(packageURL) == before)
            #expect(try FileManager.default.contentsOfDirectory(atPath: outDir.path) == ["existing.png"])
        }
    }

    @Test("refuses unavailable editions and malformed options")
    func editionsAndOptions() throws {
        let fixture = try PreviewFixture(languages: [.en])
        try fixture.withSavedPackage { packageURL in
            let outDir = try makeOutputDirectory(near: packageURL)
            let out = outDir.appending(path: "preview.png")
            try expectFailure(previewArguments(package: packageURL, fixture: fixture, shot: fixture.sceneShotID,
                                               out: out, language: "vi"),
                              code: "unavailableEdition", exit: 5, releasedStyles: [])
            #expect(!FileManager.default.fileExists(atPath: out.path))

            try expectFailure([packageURL.path, "--bogus", "x"],
                              code: "usage", exit: 2)
            try expectFailure(previewArguments(package: packageURL, fixture: fixture, shot: fixture.sceneShotID,
                                               out: out, language: "en", time: "nan"),
                              code: "invalidInput", exit: 2)
            try expectFailure(previewArguments(package: packageURL, fixture: fixture, shot: fixture.sceneShotID,
                                               out: out, language: "en", time: "1.5"),
                              code: "invalidInput", exit: 2)
            try expectFailure(previewArguments(package: packageURL, fixture: fixture, shot: fixture.sceneShotID,
                                               out: out, language: "fr"),
                              code: "invalidInput", exit: 2)
            try expectFailure([packageURL.path,
                               "--episode", "not-a-uuid", "--shot", fixture.sceneShotID.uuidString,
                               "--out", out.path, "--language", "en"],
                              code: "invalidInput", exit: 2)
            try expectFailure([packageURL.path,
                               "--episode", fixture.episodeID.uuidString, "--shot", fixture.sceneShotID.uuidString,
                               "--language", "en"],
                              code: "usage", exit: 2)
            #expect(try FileManager.default.contentsOfDirectory(atPath: outDir.path).isEmpty)
        }
    }
}
