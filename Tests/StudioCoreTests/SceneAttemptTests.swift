import Foundation
import StudioCore
import Testing

// T011 (002-scene-dsl). These are the red tests for the future Core values:
// - ValidationReport comes with T014 (gated by SCENE_VALIDATOR until then).
// - SceneAttempt and Finding come with T018 (gated by SCENE_ATTEMPT until then).
// - Candidate comes with T018 and needs ValidationReport from T014 (gated by both).
// The implementers remove the corresponding flag and disabled traits when the values land.

#if SCENE_VALIDATOR
@Suite("Validation report content (T011)")
struct ValidationReportContentTests {
    @Test("validation report is pass or ordered closed issues with only reason, path and limit",
          .disabled("T014 pending: ValidationReport is not implemented"))
    func validationReportContentLimits() throws {
        #expect(ValidationReport(issues: []).isPass)
        #expect(ValidationReport(issues: []).issues.isEmpty)

        let closedReasons = [
            "unsupportedVersion", "unknownKey", "unknownKind", "badNumber", "outOfRange", "badColor",
            "duplicateID", "badReference", "textSource", "tooManyNodes", "pathTooLong", "tooManyPoints",
            "gridTooLarge", "tooManyParticles", "tooManyEffects", "sceneTooLarge", "textTooLong",
            "badKeyframe", "costOverBudget", "deadlineExceeded", "styleNotReleased",
        ]
        for raw in closedReasons {
            #expect(ValidationReport.Reason(rawValue: raw) != nil, "missing closed reason \(raw)")
        }
        #expect(ValidationReport.Reason(rawValue: "model prose is not a refusal reason") == nil)

        let first = ValidationReport.Issue(reason: .unknownKey, path: "nodes[0].extra", limit: nil)
        let second = ValidationReport.Issue(reason: .tooManyNodes, path: "nodes", limit: 400)
        let report = ValidationReport(issues: [first, second])
        #expect(!report.isPass)
        #expect(report.issues == [first, second])
        #expect(report.issues.map(\.reason) == [.unknownKey, .tooManyNodes])
        #expect(report.issues[1].limit == 400)

        let encoded = try JSONEncoder().encode(report)
        let text = String(decoding: encoded, as: UTF8.self)
        #expect(!text.contains("model prose"))
        #expect(!text.contains("\"message\""))
        let object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let issues = try #require(object["issues"] as? [[String: Any]])
        #expect(issues.count == 2)
        for issue in issues {
            #expect(Set(issue.keys).isSubset(of: ["reason", "path", "limit"]))
        }
        #expect((issues[1]["limit"] as? NSNumber)?.intValue == 400)
        #expect(try JSONDecoder().decode(ValidationReport.self, from: encoded) == report)
    }
}
#endif

#if SCENE_ATTEMPT
@Suite("Scene attempt and finding values (T011)")
struct SceneAttemptTests {
    @Test("scene attempt cap is three and calls used stays in zero through three",
          .disabled("T012/T018 pending: SceneAttempt and SceneV1 are not implemented"))
    func callsAreCappedAtThree() throws {
        var attempt = SceneAttempt(requestID: UUID(), baseRevisionID: UUID(), shotID: UUID(), style: .review)
        #expect(attempt.callCap == 3)
        #expect(attempt.callsUsed == 0)
        #expect(attempt.outcome == nil)
        #expect(!attempt.isTerminal)

        for expected in 1...3 {
            try attempt.recordCall()
            #expect(attempt.callsUsed == expected)
            #expect(!attempt.isTerminal)
        }
        #expect(throws: (any Error).self) { try attempt.recordCall() }
        #expect(attempt.callsUsed == 3)
    }

    @Test("scene attempt records every call count with a terminal outcome",
          .disabled("T012/T018 pending: SceneAttempt and SceneV1 are not implemented"))
    func terminalOutcomesCoverZeroThroughThreeCalls() throws {
        for calls in 0...3 {
            var attempt = SceneAttempt(requestID: UUID(), baseRevisionID: UUID(), shotID: UUID(), style: .review)
            for _ in 0..<calls { try attempt.recordCall() }
            #expect(attempt.callsUsed == calls)
            #expect(!attempt.isTerminal)
            try attempt.finish(.failed)
            #expect(attempt.callsUsed == calls)
            #expect(attempt.isTerminal)
            #expect(attempt.outcome == .failed)
        }

        let outcomes: [SceneAttempt.Outcome] = [.candidate, .failed, .cancelled, .unknown]
        for outcome in outcomes {
            var attempt = SceneAttempt(requestID: UUID(), baseRevisionID: UUID(), shotID: UUID(), style: .review)
            try attempt.recordCall()
            try attempt.finish(outcome)
            #expect(attempt.outcome == outcome)
            #expect(attempt.isTerminal)
        }
    }

    @Test("terminal scene attempts cannot make another call or change outcome",
          .disabled("T012/T018 pending: SceneAttempt and SceneV1 are not implemented"))
    func terminalOutcomeIsFinal() throws {
        var attempt = SceneAttempt(requestID: UUID(), baseRevisionID: UUID(), shotID: UUID(), style: .review)
        try attempt.recordCall()
        try attempt.finish(.candidate)
        #expect(attempt.isTerminal)
        #expect(attempt.callsUsed == 1)
        #expect(throws: (any Error).self) { try attempt.recordCall() }
        #expect(attempt.callsUsed == 1)
        #expect(throws: (any Error).self) { try attempt.finish(.failed) }
        #expect(attempt.outcome == .candidate)
    }

    @Test("finding carries closed source and kind, target node and EN/VI plain text",
          .disabled("T018 pending: Finding is not implemented"))
    func findingShape() throws {
        let bilingual = LocalizedText(en: "Text is too close to the edge.", vi: "Chữ quá sát mép khung.")
        let finding = Finding(source: .lint, kind: .textOverflow, nodeID: "title", text: bilingual)
        #expect(finding.source == .lint)
        #expect(finding.kind == .textOverflow)
        #expect(finding.nodeID == "title")
        #expect(finding.text == bilingual)
        #expect(finding.text.en == bilingual.en)
        #expect(finding.text.vi == bilingual.vi)

        let critic = Finding(source: .critic, kind: .empty, nodeID: nil, text: bilingual)
        #expect(critic.source == .critic)
        #expect(critic.nodeID == nil)

        let kinds: [Finding.Kind] = [.textOverflow, .contrast, .margin, .offCanvas, .overlap, .empty]
        #expect(Set(kinds.map(\.rawValue)).count == kinds.count)
        let bytes = try JSONEncoder().encode(finding)
        #expect(try JSONDecoder().decode(Finding.self, from: bytes) == finding)

        let badSource = Data(#"{"source":"model","kind":"contrast","nodeID":"title","text":{"en":"x","vi":"y"}}"#.utf8)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(Finding.self, from: badSource) }
        let badKind = Data(#"{"source":"lint","kind":"prose","nodeID":"title","text":{"en":"x","vi":"y"}}"#.utf8)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(Finding.self, from: badKind) }
    }
}
#endif

#if SCENE_ATTEMPT && SCENE_VALIDATOR
// Candidate tests need SceneV1 (T012), ValidationReport (T014) and Candidate (T018).
@Suite("Candidate values (T011)")
struct SceneCandidateTests {
    private enum Fixture {
        static let baseRevisionID = UUID()
        static let shotID = UUID()

        static func scene() throws -> SceneV1 {
            let json = """
            {
              "version": 1,
              "style": "review",
              "palette": ["#000000"],
              "nodes": [
                {"id": "bg", "kind": "rect", "x": 0, "y": 0, "w": 1, "h": 1, "fill": "#000000"}
              ]
            }
            """
            return try JSONDecoder().decode(SceneV1.self, from: Data(json.utf8))
        }
    }

    @Test("candidate requires a passing report and only one candidate is kept per shot",
          .disabled("T012/T014/T018 pending: Candidate, ValidationReport and SceneV1 are not implemented"))
    func candidateRequiresValidationAndOnePerShot() throws {
        let scene = try Fixture.scene()
        let pass = ValidationReport(issues: [])
        let failure = ValidationReport(issues: [.init(reason: .unknownKey, path: "nodes[0].extra", limit: nil)])

        #expect(throws: (any Error).self) {
            _ = try Candidate(shotID: Fixture.shotID, baseRevisionID: Fixture.baseRevisionID,
                              scene: scene, validation: failure)
        }

        let first = try Candidate(shotID: Fixture.shotID, baseRevisionID: Fixture.baseRevisionID,
                                  scene: scene, validation: pass)
        let replacement = try Candidate(shotID: Fixture.shotID, baseRevisionID: UUID(),
                                        scene: scene, validation: pass)
        let otherShot = try Candidate(shotID: UUID(), baseRevisionID: Fixture.baseRevisionID,
                                      scene: scene, validation: pass)
        #expect(first.validation == pass)
        #expect(first.scene == scene)

        var store = Candidate.Store()
        #expect(store.isEmpty)
        #expect(store.offer(first) == nil)
        #expect(store.count == 1)
        #expect(store.candidate(for: Fixture.shotID) == first)
        #expect(store.offer(otherShot) == nil)
        #expect(store.count == 2)
        #expect(store.offer(replacement) == first)
        #expect(store.count == 2)
        #expect(store.candidate(for: Fixture.shotID) == replacement)
        #expect(store.candidate(for: otherShot.shotID) == otherShot)
    }

    @Test("candidate accepts only at an unchanged base head and is discarded when head changes",
          .disabled("T012/T014/T018 pending: Candidate, ValidationReport and SceneV1 are not implemented"))
    func candidateCommitsOnlyAgainstUnchangedBaseHead() throws {
        let scene = try Fixture.scene()
        let pass = ValidationReport(issues: [])
        let candidate = try Candidate(shotID: Fixture.shotID, baseRevisionID: Fixture.baseRevisionID,
                                      scene: scene, validation: pass)

        #expect(try candidate.accept(acceptedHead: Fixture.baseRevisionID) == scene)
        #expect(throws: (any Error).self) { _ = try candidate.accept(acceptedHead: UUID()) }

        var staleStore = Candidate.Store()
        #expect(staleStore.offer(candidate) == nil)
        let discarded = staleStore.discardStale(acceptedHead: UUID())
        #expect(discarded == [candidate])
        #expect(staleStore.isEmpty)

        var currentStore = Candidate.Store()
        #expect(currentStore.offer(candidate) == nil)
        #expect(currentStore.discardStale(acceptedHead: Fixture.baseRevisionID).isEmpty)
        #expect(currentStore.candidate(for: Fixture.shotID) == candidate)
        #expect(currentStore.discard(shotID: Fixture.shotID) == candidate)
        #expect(currentStore.isEmpty)
    }
}
#endif
