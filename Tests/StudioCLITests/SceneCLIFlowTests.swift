import CoreGraphics
import Foundation
import ImageIO
import StudioCLI
import StudioCore
import StudioProject
import Testing

private struct FlowFixture {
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

    init(languages: [EditionLanguage] = [.en, .vi]) {
        let range = FrameRange(start: 300, end: 400)
        sceneRange = range
        let line = lineID
        let claim = factID
        let fact = LocalizedText(en: "Next level", vi: "Đẳng cấp mới")
        let accepted = Self.scene(style: .flat, fill: "#102030", factID: claim)
        acceptedScene = accepted
        candidateScene = Self.scene(style: .flat, fill: "#203040", factID: claim, ghost: true)
        motionScene = Self.scene(style: .motion, fill: "#203040", factID: claim)
        let brief = ProductBrief(text: "Synthetic product brief", productName: "Flow Product",
                                 facts: [ProductFact(id: claim, text: fact)])
        let card = ShotVisual(template: .productCard, palette: .neutral, layers: [.productName])
        let acceptedVisual = ShotVisual(template: .scene, palette: .warm, layers: [.scene(accepted)],
                                        keyframes: [], grade: .brighter)
        let editions = languages.map { language in
            CutEdition(language: language, script: [ScriptLine(id: line, text: fact[language], factID: claim)])
        }
        let first = Shot(id: cardShotID, range: .init(start: 0, end: range.start), visual: card)
        let second = Shot(id: sceneShotID, range: range, visual: acceptedVisual)
        let third = Shot(id: thirdShotID, range: .init(start: range.end, end: Episode.frameCount), visual: card)
        let episode = Episode(id: episodeID, brief: brief, canonRevisionID: canonID,
                              shots: [first, second, third], editions: editions)
        let canon = CanonRevision(id: canonID, facts: [])
        let record = episode.record(revisionID: baseRevisionID)
        let revision = Revision(id: baseRevisionID, parentID: nil,
                                snapshot: .init(episodes: [record.reference], canonRevisionID: canonID,
                                                assetDigests: []))
        let project = Project(id: projectID, headRevisionID: baseRevisionID, saveToken: saveToken,
                              episodeIDs: [episodeID])
        let graph = PackageGraph(project: project, revisions: [revision], episodes: [record],
                                 canonRevisionIDs: [canonID], assets: [])
        package = ProjectPackage(graph: graph, media: [:], episodes: [record.reference: episode], canon: [canon])
    }

    private static func scene(style: SceneStyle, fill: String, factID: UUID, ghost: Bool = false) -> SceneV1 {
        var nodes = [
            SceneNode(id: "backdrop", kind: .rect, x: 0, y: 386 / 1920, w: 1, h: 0.2, fill: fill),
            SceneNode(id: "title", kind: .text, x: 0.5, y: 0.5, slot: .fact(factID.uuidString),
                      size: 0.08, color: "#FFFFFF", align: .center),
        ]
        if ghost {
            nodes.append(SceneNode(id: "ghost", kind: .rect, x: 2, y: 2, w: 0.5, h: 0.5, fill: "#FFFFFF"))
        }
        return SceneV1(style: style, nodes: nodes)
    }

    private func createSavedPackage() throws -> (root: URL, url: URL) {
        let root = URL(fileURLWithPath: "/private/tmp", isDirectory: true)
            .appending(path: "SceneCLIFlow-\(UUID().uuidString)", directoryHint: .isDirectory)
        let url = root.appending(path: "Fixture.camstudio", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        do {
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
        } catch {
            try? FileManager.default.removeItem(at: root)
            throw error
        }
        return (root, url)
    }

    func withSavedPackage(_ test: (URL) throws -> Void) throws {
        let saved = try createSavedPackage()
        defer { try? FileManager.default.removeItem(at: saved.root) }
        try test(saved.url)
    }

    func withSavedPackageAsync(_ test: (URL) async throws -> Void) async throws {
        let saved = try createSavedPackage()
        defer { try? FileManager.default.removeItem(at: saved.root) }
        try await test(saved.url)
    }
}

private func runCLI(_ arguments: [String], releasedStyles: Set<SceneStyle> = []) throws
    -> (status: Int32, stdout: Data, stderr: String, json: [String: Any]) {
    var output = Data()
    var diagnostics = ""
    let status = CLIDispatch.run(arguments: arguments, releasedStyles: releasedStyles,
                                 stdout: { output.append($0) }, stderr: { diagnostics += $0 })
    let json = try #require(JSONSerialization.jsonObject(with: output) as? [String: Any])
    return (status, output, diagnostics, json)
}

private func successResult(_ arguments: [String], releasedStyles: Set<SceneStyle> = []) throws -> [String: Any] {
    let result = try runCLI(arguments, releasedStyles: releasedStyles)
    #expect(result.status == 0)
    #expect(result.stderr.isEmpty)
    #expect(result.json["schema"] as? String == "camstudio.v1")
    #expect(result.json["ok"] as? Bool == true)
    #expect(result.json["error"] == nil)
    #expect(result.stdout.last == 0x0A)
    return try #require(result.json["result"] as? [String: Any])
}

@discardableResult
private func failureError(_ arguments: [String], releasedStyles: Set<SceneStyle> = [],
                          code: String, exit: Int32) throws -> [String: Any] {
    let result = try runCLI(arguments, releasedStyles: releasedStyles)
    #expect(result.status == exit)
    #expect(result.stderr == "camstudio: \(code)\n")
    #expect(result.json["schema"] as? String == "camstudio.v1")
    #expect(result.json["ok"] as? Bool == false)
    #expect(result.json["result"] == nil)
    #expect(result.stdout.last == 0x0A)
    let error = try #require(result.json["error"] as? [String: Any])
    #expect(error["code"] as? String == code)
    #expect(error["exit"] as? Int == Int(exit))
    return error
}

private func envelopeErrorCode(_ envelope: Envelope) -> String? {
    guard let object = try? JSONSerialization.jsonObject(with: envelope.encoded()) as? [String: Any],
          let error = object["error"] as? [String: Any] else { return nil }
    return error["code"] as? String
}

private func canonicalJSON(_ value: Any) throws -> Data {
    try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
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
    let out = packageURL.deletingLastPathComponent().appending(path: "out", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: false,
                                            attributes: [.posixPermissions: 0o700])
    return out
}

private func writeCandidate(_ scene: SceneV1, named name: String, beside packageURL: URL) throws -> (url: URL, bytes: Data) {
    let bytes = try SceneV1.decode(scene.canonicalBytes).canonicalBytes
    let url = packageURL.deletingLastPathComponent().appending(path: name)
    try bytes.write(to: url)
    return (url, bytes)
}

private func previewArguments(package: URL, fixture: FlowFixture, shot: UUID, out: URL,
                              language: String, scene: URL? = nil, time: String? = nil) -> [String] {
    var arguments = ["--json", "render", "preview", package.path,
                     "--episode", fixture.episodeID.uuidString,
                     "--shot", shot.uuidString,
                     "--out", out.path,
                     "--language", language]
    if let scene { arguments += ["--scene", scene.path] }
    if let time { arguments += ["--time", time] }
    return arguments
}

@Suite struct SceneCLIFlowTests {
    @Test func fullFixtureFlowUsesJoinedHandlersAndLeavesPackageByteIdentical() throws {
        let fixture = FlowFixture()
        try fixture.withSavedPackage { packageURL in
            let before = try packageSnapshot(packageURL)
            let outDir = try makeOutputDirectory(near: packageURL)
            let candidate = try writeCandidate(fixture.candidateScene, named: "candidate.json", beside: packageURL)
            let release: Set<SceneStyle> = [.flat]
            let episode = fixture.episodeID.uuidString
            let shot = fixture.sceneShotID.uuidString

            let context = try successResult(["--json", "context", packageURL.path], releasedStyles: release)
            let target = try #require(context["target"] as? [String: Any])
            #expect(target["projectID"] as? String == fixture.projectID.uuidString)
            #expect(target["episodeID"] as? String == fixture.episodeID.uuidString)
            #expect(target["shotID"] == nil)
            #expect(target["baseRevisionID"] as? String == fixture.baseRevisionID.uuidString)
            #expect(target["saveToken"] as? String == fixture.saveToken.uuidString)
            #expect(context["productName"] as? String == "Flow Product")
            #expect(context["languages"] as? [String] == ["en", "vi"])
            #expect(context["releasedStyles"] as? [String] == ["flat"])
            let shots = try #require(context["shots"] as? [[String: Any]])
            #expect(shots.contains { $0["shotID"] as? String == shot })

            let schema = try successResult(["--json", "scene", "schema", "--spec"], releasedStyles: release)
            #expect(Set(schema.keys) == ["sceneSchema", "specText"])
            #expect(try canonicalJSON(try #require(schema["sceneSchema"])) == canonicalJSON(SceneSchema.jsonSchema))
            #expect(schema["specText"] as? String == SceneSchema.specText)

            let validate = try successResult(
                ["--json", "scene", "validate", packageURL.path, "--episode", episode, "--shot", shot,
                 "--scene", candidate.url.path],
                releasedStyles: release)
            #expect(Set(validate.keys) == ["sceneDigest", "validation"])
            #expect(validate["sceneDigest"] as? String == Asset.sha256(of: candidate.bytes))
            let validation = try #require(validate["validation"] as? [String: Any])
            #expect((validation["issues"] as? [Any])?.isEmpty == true)

            let lint = try successResult(
                ["--json", "scene", "lint", packageURL.path, "--episode", episode, "--shot", shot,
                 "--scene", candidate.url.path],
                releasedStyles: release)
            #expect(Set(lint.keys) == ["findings", "sceneDigest", "validation"])
            #expect(lint["sceneDigest"] as? String == Asset.sha256(of: candidate.bytes))
            let lintValidation = try #require(lint["validation"] as? [String: Any])
            #expect((lintValidation["issues"] as? [Any])?.isEmpty == true)
            let findings = try #require(lint["findings"] as? [[String: Any]])
            let ghost = try #require(findings.first {
                $0["kind"] as? String == "offCanvas" && $0["nodeID"] as? String == "ghost"
            })
            #expect(ghost["source"] as? String == "lint")
            let ghostText = try #require(ghost["text"] as? [String: String])
            #expect(Set(ghostText.keys) == ["en", "vi"])
            #expect(!(ghostText["en"] ?? "").isEmpty && !(ghostText["vi"] ?? "").isEmpty)

            let count = fixture.sceneRange.end - fixture.sceneRange.start
            let enOut = outDir.appending(path: "preview-en.png")
            let en = try successResult(
                previewArguments(package: packageURL, fixture: fixture, shot: fixture.sceneShotID,
                                 out: enOut, language: "en", scene: candidate.url),
                releasedStyles: release)
            #expect(en["language"] as? String == "en")
            #expect(en["time"] as? Double == 0.5)
            #expect(en["frame"] as? Int == Int((0.5 * Double(count - 1)).rounded()))
            #expect(en["width"] as? Int == 1080)
            #expect(en["height"] as? Int == 1920)
            let enPath = try #require(en["path"] as? String)
            #expect(enPath == enOut.path)
            #expect(enPath.hasPrefix("/"))
            let enBytes = try Data(contentsOf: URL(fileURLWithPath: enPath))
            #expect(en["sha256"] as? String == Asset.sha256(of: enBytes))
            let enDimensions = try pngDimensions(enBytes)
            #expect(enDimensions.width == 1080 && enDimensions.height == 1920)
            let enTarget = try #require(en["target"] as? [String: Any])
            #expect(enTarget["projectID"] as? String == fixture.projectID.uuidString)
            #expect(enTarget["episodeID"] as? String == fixture.episodeID.uuidString)
            #expect(enTarget["shotID"] as? String == fixture.sceneShotID.uuidString)
            #expect(enTarget["baseRevisionID"] as? String == fixture.baseRevisionID.uuidString)
            #expect(enTarget["saveToken"] as? String == fixture.saveToken.uuidString)

            let viOut = outDir.appending(path: "preview-vi.png")
            let vi = try successResult(
                previewArguments(package: packageURL, fixture: fixture, shot: fixture.sceneShotID,
                                 out: viOut, language: "vi", scene: candidate.url, time: "0.25"),
                releasedStyles: [.flat])
            #expect(vi["language"] as? String == "vi")
            #expect(vi["time"] as? Double == 0.25)
            #expect(vi["frame"] as? Int == Int((0.25 * Double(count - 1)).rounded()))
            #expect(vi["width"] as? Int == 1080)
            #expect(vi["height"] as? Int == 1920)
            let viPath = try #require(vi["path"] as? String)
            #expect(viPath == viOut.path)
            let viBytes = try Data(contentsOf: URL(fileURLWithPath: viPath))
            #expect(vi["sha256"] as? String == Asset.sha256(of: viBytes))
            let viDimensions = try pngDimensions(viBytes)
            #expect(viDimensions.width == 1080 && viDimensions.height == 1920)
            #expect(en["sha256"] as? String != vi["sha256"] as? String)

            let acceptedOut = outDir.appending(path: "accepted.png")
            let accepted = try successResult(
                previewArguments(package: packageURL, fixture: fixture, shot: fixture.sceneShotID,
                                 out: acceptedOut, language: "en"),
                releasedStyles: [])
            #expect(accepted["frame"] as? Int == Int((0.5 * Double(count - 1)).rounded()))
            let acceptedBytes = try Data(contentsOf: URL(fileURLWithPath: try #require(accepted["path"] as? String)))
            #expect(accepted["sha256"] as? String == Asset.sha256(of: acceptedBytes))
            #expect(try pngDimensions(acceptedBytes).width == 1080)

            #expect(try packageSnapshot(packageURL) == before)
            #expect(try FileManager.default.contentsOfDirectory(atPath: outDir.path).sorted()
                    == ["accepted.png", "preview-en.png", "preview-vi.png"])
        }
    }

    @Test func nonMutatingRefusalsKeepExitCodesAndWriteNothing() throws {
        let fixture = FlowFixture()
        try fixture.withSavedPackage { packageURL in
            let before = try packageSnapshot(packageURL)
            let root = packageURL.deletingLastPathComponent()
            let outDir = try makeOutputDirectory(near: packageURL)
            let valid = try writeCandidate(fixture.candidateScene, named: "candidate.json", beside: packageURL)
            let motion = try writeCandidate(fixture.motionScene, named: "motion.json", beside: packageURL)
            let invalid = root.appending(path: "invalid.json")
            try Data(##"{"version":1,"style":"flat","nodes":[]}"##.utf8).write(to: invalid)
            let release: Set<SceneStyle> = [.flat]
            let episode = fixture.episodeID.uuidString
            let shot = fixture.sceneShotID.uuidString
            let out = outDir.appending(path: "out.png")

            try failureError([], code: "usage", exit: 2)
            try failureError(["--json", "scene", "validate", packageURL.path, "--episode", episode, "--shot", shot],
                             code: "usage", exit: 2)
            try failureError(["--json", "scene", "validate", packageURL.path, "--episode", "not-a-uuid",
                              "--shot", shot, "--scene", valid.url.path],
                             releasedStyles: release, code: "invalidInput", exit: 2)
            try failureError(previewArguments(package: packageURL, fixture: fixture, shot: fixture.sceneShotID,
                                              out: out, language: "en", time: "1.5"),
                             releasedStyles: release, code: "invalidInput", exit: 2)

            let sceneLink = root.appending(path: "scene-link.json")
            try FileManager.default.createSymbolicLink(at: sceneLink, withDestinationURL: valid.url)
            try failureError(["--json", "scene", "validate", packageURL.path, "--episode", episode,
                              "--shot", shot, "--scene", sceneLink.path],
                             releasedStyles: release, code: "unsafePath", exit: 2)
            let packageLink = root.appending(path: "Linked.camstudio")
            try FileManager.default.createSymbolicLink(at: packageLink, withDestinationURL: packageURL)
            try failureError(["--json", "context", packageLink.path], code: "unsafePath", exit: 2)

            let missing = root.appending(path: "missing-candidate.json")
            try failureError(["--json", "scene", "validate", packageURL.path, "--episode", episode,
                              "--shot", shot, "--scene", missing.path],
                             releasedStyles: release, code: "ioFailure", exit: 1)

            let invalidError = try failureError(
                ["--json", "scene", "validate", packageURL.path, "--episode", episode, "--shot", shot,
                 "--scene", invalid.path],
                releasedStyles: release, code: "invalidScene", exit: 3)
            #expect((invalidError["issues"] as? [Any])?.isEmpty == false)
            try failureError(previewArguments(package: packageURL, fixture: fixture, shot: fixture.sceneShotID,
                                              out: out, language: "en", scene: invalid),
                             releasedStyles: release, code: "invalidScene", exit: 3)
            #expect(!FileManager.default.fileExists(atPath: out.path))

            let styleError = try failureError(
                ["--json", "scene", "validate", packageURL.path, "--episode", episode, "--shot", shot,
                 "--scene", valid.url.path],
                code: "styleUnavailable", exit: 5)
            let styleIssues = try #require(styleError["issues"] as? [[String: Any]])
            #expect(styleIssues.contains { $0["rule"] as? String == "styleNotReleased" })
            try failureError(previewArguments(package: packageURL, fixture: fixture, shot: fixture.sceneShotID,
                                              out: out, language: "en", scene: valid.url),
                             code: "styleUnavailable", exit: 5)
            try failureError(previewArguments(package: packageURL, fixture: fixture, shot: fixture.sceneShotID,
                                              out: out, language: "en", scene: motion.url),
                             releasedStyles: release, code: "styleUnavailable", exit: 5)
            #expect(!FileManager.default.fileExists(atPath: out.path))

            try failureError(["--json", "scene", "validate", packageURL.path, "--episode", UUID().uuidString,
                              "--shot", shot, "--scene", valid.url.path],
                             releasedStyles: release, code: "missingEpisode", exit: 5)
            try failureError(["--json", "scene", "validate", packageURL.path, "--episode", episode,
                              "--shot", UUID().uuidString, "--scene", valid.url.path],
                             releasedStyles: release, code: "missingShot", exit: 5)
            try failureError(previewArguments(package: packageURL, fixture: fixture, shot: fixture.cardShotID,
                                              out: out, language: "en"),
                             code: "noAcceptedScene", exit: 5)
            #expect(!FileManager.default.fileExists(atPath: out.path))

            let existing = outDir.appending(path: "existing.png")
            try Data("prior".utf8).write(to: existing)
            try failureError(previewArguments(package: packageURL, fixture: fixture, shot: fixture.sceneShotID,
                                              out: existing, language: "en"),
                             code: "destinationExists", exit: 5)
            #expect(try Data(contentsOf: existing) == Data("prior".utf8))

            #expect(try packageSnapshot(packageURL) == before)
            #expect(try FileManager.default.contentsOfDirectory(atPath: outDir.path) == ["existing.png"])
        }
    }

    @Test func packageAndEditionRefusalsAreClassifiedWithoutMutation() throws {
        let fixture = FlowFixture()
        try fixture.withSavedPackage { packageURL in
            let manifest = packageURL.appending(path: "manifest.json")
            let original = try Data(contentsOf: manifest)
            let project = fixture.package.graph.project
            let future = Project(formatVersion: Project.supportedFormatVersions.upperBound + 1, id: project.id,
                                 headRevisionID: project.headRevisionID, saveToken: project.saveToken,
                                 episodeIDs: project.episodeIDs)
            try JSONEncoder().encode(future).write(to: manifest)
            let beforeFuture = try packageSnapshot(packageURL)
            try failureError(["--json", "context", packageURL.path], code: "unsupportedPackage", exit: 5)
            #expect(try packageSnapshot(packageURL) == beforeFuture)
            try Data("{".utf8).write(to: manifest)
            let beforeCorrupt = try packageSnapshot(packageURL)
            try failureError(["--json", "context", packageURL.path], code: "invalidPackage", exit: 5)
            #expect(try packageSnapshot(packageURL) == beforeCorrupt)
            try original.write(to: manifest)
        }

        let englishOnly = FlowFixture(languages: [.en])
        try englishOnly.withSavedPackage { packageURL in
            let before = try packageSnapshot(packageURL)
            let outDir = try makeOutputDirectory(near: packageURL)
            let out = outDir.appending(path: "vi.png")
            try failureError(previewArguments(package: packageURL, fixture: englishOnly,
                                              shot: englishOnly.sceneShotID, out: out, language: "vi"),
                             code: "unavailableEdition", exit: 5)
            #expect(!FileManager.default.fileExists(atPath: out.path))
            #expect(try packageSnapshot(packageURL) == before)
            #expect(try FileManager.default.contentsOfDirectory(atPath: outDir.path).isEmpty)
        }
    }

    @Test func expiredDeadlineAndCancelledTaskUseExitSix() async throws {
        let fixture = FlowFixture()
        try await fixture.withSavedPackageAsync { packageURL in
            let before = try packageSnapshot(packageURL)
            let expired = ContextCommand.context([packageURL.path], releasedStyles: [.flat],
                                                 deadline: CLIPath.Deadline(limit: .milliseconds(0)))
            #expect(expired.exit == 6)
            #expect(envelopeErrorCode(expired) == "deadlineExceeded")

            let task = Task { () -> (Int32, String?) in
                while !Task.isCancelled { await Task.yield() }
                let envelope = ContextCommand.context([packageURL.path], releasedStyles: [.flat])
                return (envelope.exit, envelopeErrorCode(envelope))
            }
            task.cancel()
            let (cancelledExit, cancelledCode) = await task.value
            #expect(cancelledExit == 6)
            #expect(cancelledCode == "cancelled")
            #expect(try packageSnapshot(packageURL) == before)
        }
    }
}
