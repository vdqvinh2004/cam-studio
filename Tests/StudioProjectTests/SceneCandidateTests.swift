import Foundation
import StudioCore
import StudioProject
import Testing

private enum CandidateCorpus {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appending(path: "StudioCoreTests/Fixtures/Scenes", directoryHint: .isDirectory)

    struct Expectation: Decodable {
        let file: String
        let mode: String
        let reason: String?
        let path: String?
    }

    static func expectations() throws -> [Expectation] {
        try JSONDecoder().decode([Expectation].self,
                                 from: Data(contentsOf: root.appending(path: "expectations.json")))
    }

    static func data(_ file: String) throws -> Data {
        try Data(contentsOf: root.appending(path: file))
    }

    static func context() throws -> SceneValidationContext {
        try JSONDecoder().decode(SceneValidationContext.self,
                                 from: Data(contentsOf: root.appending(path: "context.json")))
    }
}

private let rectJSON = ##"{"id":"one","kind":"rect","x":0,"y":0,"w":1,"h":1,"fill":"#FFFFFF"}"##

private func sceneJSON(_ node: String, extra: String = "") -> Data {
    Data("{\"version\":1,\"style\":\"flat\",\"nodes\":[\(node)]\(extra)}".utf8)
}

private func rectScene() -> SceneV1 {
    SceneV1(style: .flat, nodes: [SceneNode(id: "one", kind: .rect, x: 0, y: 0, w: 1, h: 1, fill: "#FFFFFF")])
}

@Suite struct SceneCandidateTests {
    @Test func strictDecodeMatchesTheHostileCorpus() throws {
        let context = try CandidateCorpus.context()
        let expectations = try CandidateCorpus.expectations()
        var sawDraftRefusal = 0
        var sawDraftPass = 0
        for entry in expectations where entry.mode == "draft" {
            let raw = try CandidateCorpus.data(entry.file)
            var data = raw
            if raw.count > SceneSchema.maxReplyBytes {
                let overflow = #expect(throws: SceneCandidate.Failure.self) {
                    try SceneCandidate.validate(raw, context: context)
                }
                #expect(overflow?.report.issues == [.init(reason: .sceneTooLarge, path: "nodes", limit: nil)])
                let object = try JSONSerialization.jsonObject(with: raw)
                data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
                #expect(data.count <= SceneSchema.maxReplyBytes)
            }
            let expected = SceneValidator.validate(data, context: context, mode: .draft)
            if let reason = entry.reason {
                let failure = #expect(throws: SceneCandidate.Failure.self) {
                    try SceneCandidate.validate(data, context: context)
                }
                #expect(failure?.report == expected, "\(entry.file) should carry the Core report")
                let first = try #require(failure?.report.issues.first, "\(entry.file)")
                #expect(first.reason.rawValue == reason, "\(entry.file)")
                #expect(first.path == entry.path, "\(entry.file)")
                sawDraftRefusal += 1
            } else {
                #expect(expected.isPass, "\(entry.file)")
                let scene = try SceneV1.decode(data)
                if SceneCost.isOverBudget(scene) {
                    let failure = #expect(throws: SceneCandidate.Failure.self) {
                        try SceneCandidate.validate(data, context: context)
                    }
                    #expect(failure?.report.issues == [
                        .init(reason: .costOverBudget, path: "$", limit: nil),
                    ])
                } else {
                    let candidate = try SceneCandidate.validate(data, context: context)
                    #expect(candidate.validation == expected, "\(entry.file)")
                    #expect(candidate.bytes == scene.canonicalBytes)
                    #expect(candidate.sceneDigest == Asset.sha256(of: scene.canonicalBytes))
                }
                sawDraftPass += 1
            }
        }
        #expect(sawDraftRefusal >= 29)
        #expect(sawDraftPass >= 4)
    }

    @Test func corpusKeepsDraftAndExportRightsSeparate() throws {
        let context = try CandidateCorpus.context()
        for entry in try CandidateCorpus.expectations() where entry.mode == "export" {
            let data = try CandidateCorpus.data(entry.file)
            let export = SceneValidator.validate(data, context: context, mode: .export)
            if let reason = entry.reason {
                let first = try #require(export.issues.first, "\(entry.file)")
                #expect(first.reason.rawValue == reason)
                #expect(first.path == entry.path)
            } else {
                #expect(export.isPass, "\(entry.file)")
            }
        }
        func photoScene(_ digest: String) -> SceneV1 {
            SceneV1(style: .flat, nodes: [
                SceneNode(id: "photo", kind: .image, x: 0.1, y: 0.1, w: 0.2, h: 0.2, assetDigest: digest),
            ])
        }
        let pending = try SceneCandidate.validate(photoScene("sha256:bbbb").canonicalBytes, context: context)
        #expect(pending.validation.isPass)
        #expect(SceneValidator.validate(pending.scene, context: context, mode: .export).issues == [
            .init(reason: .badReference, path: "nodes[0].assetDigest", limit: nil),
        ])
        let cleared = try SceneCandidate.validate(photoScene("sha256:aaaa").canonicalBytes, context: context)
        #expect(cleared.validation.isPass)
        #expect(SceneValidator.validate(cleared.scene, context: context, mode: .export).isPass)
    }

    @Test func refusesMalformedUtf8DuplicateKeysProseCodeAndExcessDepth() throws {
        let context = SceneValidationContext()

        let duplicate = sceneJSON(rectJSON.replacingOccurrences(of: #""x":0"#, with: #""x":0,"x":1"#))
        let duplicateFailure = #expect(throws: SceneCandidate.Failure.self) {
            try SceneCandidate.validate(duplicate, context: context)
        }
        #expect(duplicateFailure?.report.issues == [
            .init(reason: .unknownKey, path: "nodes[0].x", limit: nil),
        ])

        let badUTF8 = Data([0x7B, 0xFF, 0x7D])
        let utf8Failure = #expect(throws: SceneCandidate.Failure.self) {
            try SceneCandidate.validate(badUTF8, context: context)
        }
        #expect(utf8Failure?.report.issues == [.init(reason: .unknownKey, path: "", limit: nil)])

        let valid = try #require(String(data: sceneJSON(rectJSON), encoding: .utf8))
        for (name, data) in [
            ("code fence", Data("```json\n\(valid)\n```".utf8)),
            ("prose", Data("Here is the scene:\n\(valid)".utf8)),
        ] {
            let failure = #expect(throws: SceneCandidate.Failure.self, "\(name)") {
                try SceneCandidate.validate(data, context: context)
            }
            #expect(failure?.report.issues == [.init(reason: .badNumber, path: "", limit: nil)])
            #expect(failure?.report.issues.count == 1)
        }

        for trailing in [valid + "\n" + valid, valid + " trailing"] {
            let failure = #expect(throws: SceneCandidate.Failure.self) {
                try SceneCandidate.validate(Data(trailing.utf8), context: context)
            }
            #expect(failure?.report.issues == [.init(reason: .unknownKey, path: "", limit: nil)])
        }

        for number in ["1e400", "-1e400", "NaN", "Infinity"] {
            let malformed = sceneJSON(rectJSON.replacingOccurrences(of: #""x":0"#, with: "\"x\":\(number)"))
            let failure = #expect(throws: SceneCandidate.Failure.self, "\(number)") {
                try SceneCandidate.validate(malformed, context: context)
            }
            #expect(failure?.report.issues == [
                .init(reason: .badNumber, path: "nodes[0].x", limit: nil),
            ])
        }

        let depth = SceneLimits.maxJSONDepth + 1
        let nested = Data((String(repeating: "[", count: depth) + "0" + String(repeating: "]", count: depth)).utf8)
        let depthFailure = #expect(throws: SceneCandidate.Failure.self) {
            try SceneCandidate.validate(nested, context: context)
        }
        #expect(depthFailure?.report.issues.first?.reason == .sceneTooLarge)

        let secretKey = sceneJSON(rectJSON, extra: ",\"secretKey\":\"do-not-echo\"")
        let secretFailure = #expect(throws: SceneCandidate.Failure.self) {
            try SceneCandidate.validate(secretKey, context: context)
        }
        #expect(secretFailure?.report.issues == [.init(reason: .unknownKey, path: "secretKey", limit: nil)])
    }

    @Test func boundsRawInputAtTheSharedSceneSchemaLimitBeforeParsing() throws {
        let fixture = try SceneFixtures()
        try fixture.withSavedPackage { url in
            let saved = try SceneProjectContext.read(from: url, episodeID: fixture.secondID,
                                                     shotID: fixture.sceneShotID, releasedStyles: [.flat])
            let canonical = fixture.candidate().canonicalBytes
            let expectedBytes = try SceneV1.decode(canonical).canonicalBytes
            #expect(SceneSchema.maxReplyBytes == 128 * 1024)
            let padded = canonical + Data(repeating: 0x20, count: SceneSchema.maxReplyBytes - canonical.count)
            #expect(padded.count == SceneSchema.maxReplyBytes)
            let accepted = try SceneCandidate.validate(padded, in: saved)
            #expect(accepted.bytes == expectedBytes)

            let overflow = #expect(throws: SceneCandidate.Failure.self) {
                try SceneCandidate.validate(padded + Data([0x20]), in: saved)
            }
            #expect(overflow?.report.issues == [.init(reason: .sceneTooLarge, path: "nodes", limit: nil)])

            let unparsedOverflow = Data(repeating: 0x7B, count: SceneSchema.maxReplyBytes + 1)
            let beforeParse = #expect(throws: SceneCandidate.Failure.self) {
                try SceneCandidate.validate(unparsedOverflow, in: saved)
            }
            #expect(beforeParse?.report.issues == [.init(reason: .sceneTooLarge, path: "nodes", limit: nil)])
        }
    }

    @Test func canonicalizesBytesAndDigestForEquivalentFormatting() throws {
        let scene = rectScene()
        let compact = scene.canonicalBytes
        let object = try #require(try JSONSerialization.jsonObject(with: compact) as? [String: Any])
        let pretty = try JSONSerialization.data(withJSONObject: object,
                                                options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        #expect(pretty != compact)
        let fromCompact = try SceneCandidate.validate(compact, context: SceneValidationContext())
        let fromPretty = try SceneCandidate.validate(pretty, context: SceneValidationContext())
        #expect(fromCompact.bytes == compact)
        #expect(fromPretty.bytes == compact)
        #expect(fromCompact.sceneDigest == Asset.sha256(of: compact))
        #expect(fromPretty.sceneDigest == fromCompact.sceneDigest)
        #expect(fromCompact.validation == fromPretty.validation)
        #expect(fromCompact.scene == scene)
        #expect(fromPretty.scene == scene)
    }

    @Test func refusesOverBudgetScenesAfterTheDraftValidatorPasses() throws {
        let nodes = (0..<SceneLimits.maxNodes).map {
            SceneNode(id: "n\($0)", kind: .rect, x: 0, y: 0, w: 1, h: 1, fill: "#FFFFFF")
        }
        let expensive = SceneV1(style: .flat, nodes: nodes)
        #expect(SceneValidator.validate(expensive, context: SceneValidationContext()).isPass)
        #expect(!SceneCost.estimate(expensive).withinBudget)
        let failure = #expect(throws: SceneCandidate.Failure.self) {
            try SceneCandidate.validate(expensive.canonicalBytes, context: SceneValidationContext())
        }
        #expect(failure?.report.issues == [.init(reason: .costOverBudget, path: "$", limit: nil)])
    }

    @Test func bindsReferencesOnlyToTheSelectedSavedEpisodeTarget() throws {
        let fixture = try SceneFixtures()
        try fixture.withSavedPackage { url in
            let saved = try SceneProjectContext.read(from: url, episodeID: fixture.secondID,
                                                     shotID: fixture.sceneShotID, releasedStyles: [.flat])
            #expect(saved.target.shotID == fixture.sceneShotID)
            let valid = try SceneCandidate.validate(fixture.candidate().canonicalBytes, in: saved)
            #expect(valid.validation.isPass)
            #expect(valid.scene == (try SceneV1.decode(fixture.candidate().canonicalBytes)))

            func textScene(_ slot: SceneTextSlot) -> SceneV1 {
                SceneV1(style: .flat, nodes: [
                    SceneNode(id: "text", kind: .text, x: 0.5, y: 0.5, slot: slot, size: 0.05, color: "#FFFFFF"),
                ])
            }
            func characterScene(pose: String, expression: String = "neutral") -> SceneV1 {
                SceneV1(style: .flat, nodes: [
                    SceneNode(id: "host", kind: .character, x: 0.2, y: 0.2, size: 0.4,
                              ref: "host", pose: pose, expression: expression),
                ])
            }
            func expectRefusal(_ scene: SceneV1, in context: SceneProjectContext,
                               _ expected: [ValidationReport.Issue]) {
                let failure = #expect(throws: SceneCandidate.Failure.self) {
                    try SceneCandidate.validate(scene.canonicalBytes, in: context)
                }
                #expect(failure?.report.issues == expected)
            }
            func badReference(_ path: String) -> [ValidationReport.Issue] {
                [.init(reason: .badReference, path: path, limit: nil)]
            }

            let briefFact = textScene(.fact(fixture.briefFactID.uuidString))
            #expect(try SceneCandidate.validate(briefFact.canonicalBytes, in: saved).validation.isPass)
            let canonFact = textScene(.fact(fixture.secondFactID.uuidString))
            #expect(try SceneCandidate.validate(canonFact.canonicalBytes, in: saved).validation.isPass)
            expectRefusal(textScene(.fact(fixture.firstFactID.uuidString)), in: saved, badReference("nodes[0].slot.id"))
            expectRefusal(textScene(.line(fixture.unpairedLineID.uuidString)), in: saved, badReference("nodes[0].slot.id"))
            expectRefusal(textScene(.line(fixture.firstLineID.uuidString)), in: saved, badReference("nodes[0].slot.id"))
            let lineScene = textScene(.line(fixture.secondLineID.uuidString))
            #expect(try SceneCandidate.validate(lineScene.canonicalBytes, in: saved).validation.isPass)

            expectRefusal(fixture.candidate(photoDigest: fixture.otherEpisodePhoto.digest), in: saved,
                          badReference("nodes[0].assetDigest"))
            let clearedPhoto = try SceneCandidate.validate(
                fixture.candidate(photoDigest: fixture.canonPhoto.digest).canonicalBytes, in: saved)
            #expect(clearedPhoto.validation.isPass)
            #expect(SceneValidator.validate(clearedPhoto.scene, context: saved.validationContext, mode: .export).isPass)
            #expect(SceneValidator.validate(valid.scene, context: saved.validationContext, mode: .export).issues == [
                .init(reason: .badReference, path: "nodes[0].assetDigest", limit: nil),
            ])

            #expect(try SceneCandidate.validate(characterScene(pose: "point").canonicalBytes, in: saved).validation.isPass)
            expectRefusal(characterScene(pose: "idle"), in: saved, badReference("nodes[0].pose"))
            expectRefusal(characterScene(pose: "point", expression: "happy"), in: saved,
                          badReference("nodes[0].expression"))

            let motionFailure = #expect(throws: SceneCandidate.Failure.self) {
                try SceneCandidate.validate(fixture.candidate(style: .motion).canonicalBytes, in: saved)
            }
            #expect(motionFailure?.report.issues == [.init(reason: .styleNotReleased, path: "style", limit: nil)])
            let noRelease = try SceneProjectContext.read(from: url, episodeID: fixture.secondID,
                                                         shotID: fixture.sceneShotID)
            let noReleaseFailure = #expect(throws: SceneCandidate.Failure.self) {
                try SceneCandidate.validate(fixture.candidate().canonicalBytes, in: noRelease)
            }
            #expect(noReleaseFailure?.report.issues == [.init(reason: .styleNotReleased, path: "style", limit: nil)])

            let first = try SceneProjectContext.read(from: url, episodeID: fixture.firstID,
                                                     shotID: fixture.firstShotID, releasedStyles: [.flat])
            expectRefusal(fixture.candidate(), in: first, [
                .init(reason: .badReference, path: "nodes[0].assetDigest", limit: nil),
                .init(reason: .badReference, path: "nodes[1].slot.id", limit: nil),
            ])
            let firstLine = textScene(.line(fixture.firstLineID.uuidString))
            #expect(try SceneCandidate.validate(firstLine.canonicalBytes, in: first).validation.isPass)
            expectRefusal(textScene(.line(fixture.secondLineID.uuidString)), in: first, badReference("nodes[0].slot.id"))
            #expect(try SceneCandidate.validate(characterScene(pose: "idle").canonicalBytes, in: first).validation.isPass)
            expectRefusal(characterScene(pose: "point"), in: first, badReference("nodes[0].pose"))
        }
    }

    @Test func lintIsAdvisoryAndUsesTheSameSelectedSavedTarget() throws {
        let fixture = try SceneFixtures()
        try fixture.withSavedPackage { url in
            let saved = try SceneProjectContext.read(from: url, episodeID: fixture.secondID,
                                                     shotID: fixture.sceneShotID, releasedStyles: [.flat])
            let base = fixture.candidate()
            let ghost = SceneNode(id: "ghost", kind: .rect, x: 2, y: 2, w: 0.5, h: 0.5, fill: "#FFFFFF")
            let ghostScene = SceneV1(style: base.style, palette: base.palette, background: base.background,
                                     lowres: base.lowres, nodes: base.nodes + [ghost], camera: base.camera,
                                     effects: base.effects)
            let candidate = try SceneCandidate.validate(ghostScene.canonicalBytes, in: saved)
            #expect(candidate.validation.isPass)
            let findings = candidate.findings(in: saved)
            #expect(findings.contains { $0.source == .lint && $0.kind == .offCanvas && $0.nodeID == "ghost" })
            #expect(findings.allSatisfy { !$0.text.en.isEmpty && !$0.text.vi.isEmpty })
            #expect(candidate.validation.isPass)
            let expectedGhost = try SceneV1.decode(ghostScene.canonicalBytes)
            #expect(candidate.scene == expectedGhost)
            #expect(candidate.bytes == expectedGhost.canonicalBytes)
            #expect(candidate.sceneDigest == Asset.sha256(of: expectedGhost.canonicalBytes))

            let slots: [(String, SceneTextSlot)] = [
                ("product", .productName),
                ("line", .line(fixture.secondLineID.uuidString)),
                ("fact", .fact(fixture.secondFactID.uuidString)),
                ("brief-fact", .fact(fixture.briefFactID.uuidString)),
            ]
            let textNodes = slots.map { id, slot in
                SceneNode(id: id, kind: .text, x: 0.99, y: 0.5, slot: slot, size: 0.05,
                          color: "#FFFFFF", align: .left)
            }
            let textCandidate = try SceneCandidate.validate(
                SceneV1(style: .flat, nodes: textNodes).canonicalBytes, in: saved)
            let textFindings = textCandidate.findings(in: saved)
            for (id, _) in slots {
                #expect(textFindings.contains { $0.kind == .textOverflow && $0.nodeID == id },
                        "lint did not resolve the selected saved slot for \(id)")
            }

            let containedPhoto = SceneNode(id: "photo", kind: .image, x: 0.2, y: 0.2, w: 0.5, h: 0.2,
                                           assetDigest: fixture.pendingPhoto.digest, fit: .contain)
            let probe = SceneNode(id: "probe", kind: .rect, x: 0.2, y: 0.2, w: 0.16, h: 0.2, fill: "#000000")
            let photoCandidate = try SceneCandidate.validate(
                SceneV1(style: .flat, nodes: [containedPhoto, probe]).canonicalBytes, in: saved)
            let photoFindings = photoCandidate.findings(in: saved)
            #expect(!photoFindings.contains { $0.kind == .overlap && $0.nodeID == "probe" },
                    "lint ignored the admitted photo dimensions from the selected saved target")
        }
    }

}

