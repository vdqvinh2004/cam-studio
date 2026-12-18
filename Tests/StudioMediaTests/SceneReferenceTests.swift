import Foundation
import StudioCore
import Testing

// T020 (002-scene-dsl): Media loads the four Core reference scenes in place (no copies; Media writes
// no scene JSON) and confirms each uses slot-based text only. Media owns only its golden inputs under
// Tests/StudioMediaTests/Fixtures/Scenes/ (FR-002, FR-010).

enum SceneReferenceFixtures {
    static let styles = ["pixel", "flat", "motion", "review"]

    static let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
    static let coreReferenceDirectory = repoRoot
        .appending(path: "Tests/StudioCoreTests/Fixtures/Scenes/reference", directoryHint: .isDirectory)
    static let mediaFixtureDirectory = repoRoot
        .appending(path: "Tests/StudioMediaTests/Fixtures/Scenes", directoryHint: .isDirectory)

    static func sceneData(_ style: String) throws -> Data {
        try Data(contentsOf: coreReferenceDirectory.appending(path: "\(style).json"))
    }

    static func scene(_ style: String) throws -> SceneV1 {
        try SceneV1.decode(try sceneData(style))
    }

    static func slotTextInput() throws -> SlotTextInput {
        try JSONDecoder().decode(SlotTextInput.self,
                                 from: Data(contentsOf: mediaFixtureDirectory.appending(path: "slot-text.json")))
    }

    struct SlotTextInput: Decodable {
        let productName: LocalizedText
        let lines: [String: LocalizedText]
        let facts: [String: LocalizedText]
    }
}

@Suite("Scene reference fixtures (T020)")
struct SceneReferenceFixtureTests {
    @Test("the four reference scenes load from Core fixtures and decode as SceneV1",
          arguments: SceneReferenceFixtures.styles)
    func referenceScenesLoad(style: String) throws {
        let scene = try SceneReferenceFixtures.scene(style)
        #expect(scene.style.rawValue == style)
        #expect(scene.version == SceneLimits.supportedVersion)
        #expect((SceneLimits.minNodes...SceneLimits.maxNodes).contains(scene.nodes.count))
        #expect(Set(scene.nodes.map(\.id)).count == scene.nodes.count)
        if style == "pixel" {
            #expect(scene.lowres != nil)
        }
    }

    @Test("Media fixture directory holds golden inputs only, with no scene JSON copies")
    func noSceneCopiesInMediaFixtures() throws {
        let directory = SceneReferenceFixtures.mediaFixtureDirectory
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        #expect(files.contains { $0.lastPathComponent == "slot-text.json" })
        for file in files where file.pathExtension == "json" {
            let name = file.deletingPathExtension().lastPathComponent
            #expect(!SceneReferenceFixtures.styles.contains(name), "scene copy \(file.lastPathComponent)")
            let value = try JSONSerialization.jsonObject(with: Data(contentsOf: file))
            if let object = value as? [String: Any] {
                #expect(object["nodes"] == nil, "scene data in \(file.lastPathComponent)")
                #expect(object["style"] == nil, "scene data in \(file.lastPathComponent)")
            }
        }
    }

    @Test("every reference text node is slot-based and carries no literal text",
          arguments: SceneReferenceFixtures.styles)
    func slotBasedTextOnly(style: String) throws {
        let data = try SceneReferenceFixtures.sceneData(style)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let nodes = try #require(object["nodes"] as? [[String: Any]])
        var textNodes = 0
        for node in nodes where node["kind"] as? String == "text" {
            textNodes += 1
            #expect(node["text"] == nil, "literal text in \(style).\(node["id"] ?? "")")
            let slot = try #require(node["slot"] as? [String: Any], "text node without slot in \(style)")
            let kind = try #require(slot["slot"] as? String)
            switch kind {
            case "productName":
                #expect(Set(slot.keys) == ["slot"])
            case "line", "fact":
                #expect(Set(slot.keys) == ["slot", "id"])
                #expect((slot["id"] as? String)?.isEmpty == false)
            case "label":
                #expect(Set(slot.keys) == ["slot", "name"])
                #expect((slot["name"] as? String)?.isEmpty == false)
            default:
                Issue.record("unknown slot source \(kind) in \(style)")
            }
        }
        let scene = try SceneV1.decode(data)
        #expect(scene.nodes.filter { $0.kind == .text }.count == textNodes)
        if style == "review" {
            #expect(textNodes > 0)
        }
    }

    @Test("Media slot-text golden input resolves every reference slot in EN and VI")
    func slotTextGoldenInputResolvesReferenceSlots() throws {
        let input = try SceneReferenceFixtures.slotTextInput()
        for language in [EditionLanguage.en, EditionLanguage.vi] {
            func check(_ text: String, _ label: String) {
                #expect(!text.isEmpty, "\(label) \(language)")
                #expect(text.count <= SceneLimits.maxTextCharacters, "\(label) \(language)")
            }
            check(input.productName[language], "productName")
            for style in SceneReferenceFixtures.styles {
                let scene = try SceneReferenceFixtures.scene(style)
                for node in scene.nodes where node.kind == .text {
                    let slot = try #require(node.slot)
                    switch slot {
                    case .productName:
                        check(input.productName[language], "\(style).\(node.id) productName")
                    case let .line(id):
                        let text = try #require(input.lines[id]?[language], "\(style).\(node.id) line \(id)")
                        check(text, "\(style).\(node.id) line \(id)")
                    case let .fact(id):
                        let text = try #require(input.facts[id]?[language], "\(style).\(node.id) fact \(id)")
                        check(text, "\(style).\(node.id) fact \(id)")
                    case let .label(name):
                        let text = try #require(SceneLabels.text(for: name, language: language),
                                                "\(style).\(node.id) label \(name)")
                        check(text, "\(style).\(node.id) label \(name)")
                    }
                }
            }
        }
        #expect(input.productName.vi.unicodeScalars.contains { $0.value > 127 })
        #expect(input.lines["l1"]?.vi.unicodeScalars.contains { $0.value > 127 } == true)
        #expect(input.facts["f1"]?.vi.unicodeScalars.contains { $0.value > 127 } == true)
    }
}
