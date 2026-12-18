import Foundation
import StudioCore
import Testing

// T008 (002-scene-dsl). Fixture integrity and validator assertions.

enum SceneFixtures {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .appending(path: "Fixtures/Scenes", directoryHint: .isDirectory)

    struct Expectation: Decodable {
        let file: String
        let mode: String
        let reason: String?
        let path: String?
    }

    /// Closed refusal list from contracts/scene-schema.md. A corpus entry must use one of these.
    static let closedReasons: Set<String> = [
        "unsupportedVersion", "unknownKey", "unknownKind", "badNumber", "outOfRange", "badColor", "duplicateID",
        "badReference", "textSource", "tooManyNodes", "pathTooLong", "tooManyPoints", "gridTooLarge",
        "tooManyParticles", "tooManyEffects", "sceneTooLarge", "textTooLong", "badKeyframe", "costOverBudget",
        "deadlineExceeded", "styleNotReleased",
    ]

    static func expectations() throws -> [Expectation] {
        try JSONDecoder().decode([Expectation].self, from: Data(contentsOf: root.appending(path: "expectations.json")))
    }

    static func sceneData(_ file: String) throws -> Data {
        try Data(contentsOf: root.appending(path: file))
    }

    static func jsonFiles(in directory: String) throws -> Set<String> {
        let dir = root.appending(path: directory, directoryHint: .isDirectory)
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        return Set(names.filter { $0.hasSuffix(".json") }.map { "\(directory)/\($0)" })
    }
}

@Suite("Scene fixtures (T007)")
struct SceneFixtureTests {
    @Test("corpus has at least 20 bad replies, one per listed defect")
    func corpusSize() throws {
        let corpus = try SceneFixtures.expectations().filter { $0.file.hasPrefix("corpus/") }
        #expect(corpus.count >= 20)
        #expect(Set(corpus.map(\.file)).count == corpus.count)
    }

    @Test("every fixture file has exactly one manifest entry, and no entry is missing")
    func manifestCoversFiles() throws {
        let expected = try SceneFixtures.jsonFiles(in: "corpus")
            .union(SceneFixtures.jsonFiles(in: "export"))
            .union(SceneFixtures.jsonFiles(in: "reference"))
        let listed = try SceneFixtures.expectations().map(\.file)
        #expect(Set(listed) == expected)
        #expect(listed.count == expected.count)
    }

    @Test("every expected refusal uses a reason from the closed list")
    func reasonsAreClosed() throws {
        for entry in try SceneFixtures.expectations() {
            if let reason = entry.reason {
                #expect(SceneFixtures.closedReasons.contains(reason), "\(entry.file): \(reason)")
                #expect(entry.path?.isEmpty == false, "\(entry.file) needs a path")
            }
        }
    }

    @Test("reference scenes are version 1, one per style, and use slot-based text only",
          arguments: ["pixel", "flat", "motion", "review"])
    func referenceScenes(style: String) throws {
        let object = try JSONSerialization.jsonObject(with: SceneFixtures.sceneData("reference/\(style).json"))
        let scene = try #require(object as? [String: Any])
        #expect(scene["version"] as? Int == 1)
        #expect(scene["style"] as? String == style)
        let nodes = try #require(scene["nodes"] as? [[String: Any]])
        #expect((1...400).contains(nodes.count))
        for node in nodes where node["kind"] as? String == "text" {
            #expect(node["text"] == nil, "literal text key in \(style)")
            #expect(node["slot"] is [String: Any], "text node without slot object in \(style)")
        }
    }
}

// Enabled with T014: `SceneValidator` and `ValidationReport` exist.
@Suite("Scene validator over the corpus (T008)")
struct SceneValidatorTests {
    @Test("every corpus file is refused with its listed reason and path",
          arguments: try! SceneFixtures.expectations().filter { $0.mode == "draft" && $0.reason != nil })
    func corpusRefused(entry: SceneFixtures.Expectation) throws {
        let report = SceneValidator.validate(try SceneFixtures.sceneData(entry.file),
                                             context: try sceneContext(), mode: .draft)
        let first = try #require(report.issues.first, "\(entry.file) should be refused")
        #expect(first.reason.rawValue == entry.reason)
        #expect(first.path == entry.path)
    }

    @Test("every reference scene passes draft validation",
          arguments: ["pixel", "flat", "motion", "review"])
    func referenceScenesPass(style: String) throws {
        let report = SceneValidator.validate(try SceneFixtures.sceneData("reference/\(style).json"),
                                             context: try sceneContext(), mode: .draft)
        #expect(report.isPass, "\(style): \(report.issues)")
    }

    @Test("an image node is refused for export unless its asset is admitted with exportUse cleared",
          arguments: try! SceneFixtures.expectations().filter { $0.mode == "export" })
    func exportImageGate(entry: SceneFixtures.Expectation) throws {
        let report = SceneValidator.validate(try SceneFixtures.sceneData(entry.file),
                                             context: try sceneContext(), mode: .export)
        if let reason = entry.reason {
            let first = try #require(report.issues.first, "\(entry.file) should be refused for export")
            #expect(first.reason.rawValue == reason)
            #expect(first.path == entry.path)
        } else {
            #expect(report.isPass, "\(entry.file): \(report.issues)")
        }
    }
}

private func sceneContext() throws -> SceneValidationContext {
    try JSONDecoder().decode(SceneValidationContext.self,
                             from: Data(contentsOf: SceneFixtures.root.appending(path: "context.json")))
}
