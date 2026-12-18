import CoreFoundation
import Foundation
import StudioCore
import Testing

// T019 (002-scene-dsl). The schema is a shared Claude/Codex structured-output contract, so the test
// checks it against the committed reference scenes with the same small keyword subset it emits.

private enum SceneSchemaFixtures {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .appending(path: "Fixtures/Scenes", directoryHint: .isDirectory)

    static func reference(_ style: String) throws -> [String: Any] {
        let data = try Data(contentsOf: root.appending(path: "reference/\(style).json"))
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return object
    }

    static func transportedSchema() throws -> [String: Any] {
        let schema = SceneSchema.jsonSchema
        #expect(JSONSerialization.isValidJSONObject(schema))
        let bytes = try JSONSerialization.data(withJSONObject: schema, options: [.sortedKeys])
        guard let object = try JSONSerialization.jsonObject(with: bytes) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return object
    }
}

private func schemaNumber(_ value: Any) -> NSNumber? {
    guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
          number.doubleValue.isFinite else { return nil }
    return number
}

/// Validates the subset of JSON Schema emitted by `SceneSchema` (anyOf, type, enum, object
/// properties/required/additionalProperties, array items). It is intentionally the only validator in
/// this test; no third-party schema package or live CLI is involved.
private func schemaAccepts(_ value: Any, schema: [String: Any]) -> Bool {
    if let options = schema["anyOf"] as? [[String: Any]] {
        return options.contains { schemaAccepts(value, schema: $0) }
    }
    if let allowed = schema["enum"] as? [Any] {
        let matched = allowed.contains { candidate in
            if let expected = candidate as? String, let actual = value as? String {
                return expected == actual
            }
            if let expected = schemaNumber(candidate), let actual = schemaNumber(value) {
                return expected.doubleValue == actual.doubleValue
            }
            return false
        }
        if !matched { return false }
    }
    guard let type = schema["type"] as? String else { return true }
    switch type {
    case "object":
        guard let object = value as? [String: Any] else { return false }
        let properties = schema["properties"] as? [String: Any] ?? [:]
        for key in schema["required"] as? [String] ?? [] where object[key] == nil { return false }
        for (key, member) in object {
            if let propertySchema = properties[key] as? [String: Any] {
                guard schemaAccepts(member, schema: propertySchema) else { return false }
            } else if let additional = schema["additionalProperties"] {
                if let allowed = additional as? Bool {
                    guard allowed else { return false }
                } else if let additionalSchema = additional as? [String: Any] {
                    guard schemaAccepts(member, schema: additionalSchema) else { return false }
                } else {
                    return false
                }
            }
        }
        return true
    case "array":
        guard let array = value as? [Any] else { return false }
        guard let itemSchema = schema["items"] as? [String: Any] else { return true }
        return array.allSatisfy { schemaAccepts($0, schema: itemSchema) }
    case "string":
        return value is String
    case "integer":
        guard let number = schemaNumber(value) else { return false }
        return number.doubleValue.rounded() == number.doubleValue
    case "number":
        return schemaNumber(value) != nil
    default:
        return false
    }
}

private func schemaKeywords(_ value: Any, into keywords: inout Set<String>) {
    if let array = value as? [Any] {
        for item in array { schemaKeywords(item, into: &keywords) }
        return
    }
    guard let object = value as? [String: Any] else { return }
    for (key, child) in object {
        keywords.insert(key)
        if key == "properties", let properties = child as? [String: Any] {
            for propertySchema in properties.values { schemaKeywords(propertySchema, into: &keywords) }
        } else {
            schemaKeywords(child, into: &keywords)
        }
    }
}

@Suite("Scene schema (T019)")
struct SceneSchemaTests {
    @Test("the schema accepts every reference scene", arguments: ["pixel", "flat", "motion", "review"])
    func acceptsReferenceScenes(style: String) throws {
        let schema = try SceneSchemaFixtures.transportedSchema()
        let scene = try SceneSchemaFixtures.reference(style)
        #expect(schemaAccepts(scene, schema: schema), "\(style) reference scene was refused by the schema")
    }

    @Test("the schema refuses unknown keys, unknown kinds and literal text")
    func refusesOutsideClosedShape() throws {
        let schema = try SceneSchemaFixtures.transportedSchema()

        var unknownTop = try SceneSchemaFixtures.reference("review")
        unknownTop["extra"] = "not allowed"
        #expect(!schemaAccepts(unknownTop, schema: schema))

        var literalText = try SceneSchemaFixtures.reference("review")
        var nodes = try #require(literalText["nodes"] as? [[String: Any]])
        let textIndex = try #require(nodes.firstIndex { $0["kind"] as? String == "text" })
        var textNode = nodes[textIndex]
        textNode["text"] = "free-form claim"
        nodes[textIndex] = textNode
        literalText["nodes"] = nodes
        #expect(!schemaAccepts(literalText, schema: schema))

        var unknownKind = try SceneSchemaFixtures.reference("flat")
        var flatNodes = try #require(unknownKind["nodes"] as? [[String: Any]])
        var firstNode = flatNodes[0]
        firstNode["kind"] = "circle"
        flatNodes[0] = firstNode
        unknownKind["nodes"] = flatNodes
        #expect(!schemaAccepts(unknownKind, schema: schema))
    }

    @Test("the schema keeps only shared structured-output keywords and no size or numeric bounds")
    func usesOnlySharedKeywords() throws {
        let schema = try SceneSchemaFixtures.transportedSchema()
        var keywords = Set<String>()
        schemaKeywords(schema, into: &keywords)
        let shared: Set<String> = ["type", "properties", "required", "additionalProperties", "items", "enum", "anyOf"]
        #expect(keywords.isSubset(of: shared), "unexpected schema keywords: \(keywords.subtracting(shared))")
        #expect(schema["additionalProperties"] as? Bool == false)
        let properties = try #require(schema["properties"] as? [String: Any])
        #expect(Set(properties.keys) == ["version", "style", "palette", "background", "lowres", "nodes", "camera", "effects"])
    }

    @Test("the short scene spec covers the contract and stays short")
    func specTextCoversContract() {
        let text = SceneSchema.specText
        #expect(text.utf8.count > 1_000)
        #expect(text.utf8.count <= 6_000)
        for token in ["SceneV1", "1080x1920", "version", "style", "palette", "background", "lowres", "nodes",
                      "camera", "effects", "pixelGrid", "slot", "productName", "fact", "label", "linear",
                      "inOut", "posterize", "400", "64", "140", "no prose", "no code fence"] {
            #expect(text.contains(token), "spec text missing \(token)")
        }
    }
}
