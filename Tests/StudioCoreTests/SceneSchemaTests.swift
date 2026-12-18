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

    @Test("structured enums and Core agree, including the live particle preset failure")
    func closedValuesMatchDecoder() throws {
        let schema = try SceneSchemaFixtures.transportedSchema()
        let properties = try #require(schema["properties"] as? [String: [String: Any]])
        let items = try #require(properties["nodes"]?["items"] as? [String: Any])
        let variants = try #require(items["anyOf"] as? [[String: Any]])
        let kindEnums = variants.compactMap { ($0["properties"] as? [String: [String: Any]])?["kind"]?["enum"] as? [String] }
        #expect(Set(kindEnums.flatMap { $0 }) == Set(SceneNode.Kind.allCases.map(\.rawValue)))
        let base: [String: Any] = ["version": 1, "style": "flat", "background": ["top": "#000000", "bottom": "#000000"],
                                   "palette": [], "effects": []]
        let particle: [String: Any] = ["id": "specks", "kind": "particles", "seed": 3, "count": 20,
                                       "x": 0, "y": 0, "w": 1, "h": 1, "size": 0.01, "color": "#ABCDEF"]
        func check(_ nodes: [[String: Any]], extra: [String: Any] = [:], accepts: Bool) throws {
            let scene = base.merging(extra) { _, new in new }.merging(["nodes": nodes]) { _, new in new }
            let bytes = try JSONSerialization.data(withJSONObject: scene)
            #expect(schemaAccepts(scene, schema: schema) == accepts)
            #expect(SceneValidator.validate(bytes).isPass == accepts)
        }
        try check([particle], accepts: true) // Omission has the same behavior as scatter.
        for preset in SceneParticlePreset.allCases.map(\.rawValue) + ["sparkles"] {
            try check([particle.merging(["preset": preset]) { _, new in new }],
                      accepts: SceneParticlePreset(rawValue: preset) != nil)
        }
        for kind in SceneEffect.Kind.allCases.map(\.rawValue) + ["glow"] {
            let effect: [String: Any] = kind == "posterize" ? ["kind": kind, "levels": 2] : ["kind": kind, "amount": 0]
            try check([particle], extra: ["effects": [effect]], accepts: SceneEffect.Kind(rawValue: kind) != nil)
        }
        for ease in SceneEase.allCases.map(\.rawValue) + ["easeIn"] {
            let keyframe: [String: Any] = ["t": 0, "scale": 1, "x": 0, "y": 0, "ease": ease]
            let anim: [[String: Any]] = [["prop": "opacity", "keys": [[0, 1], [1, 1]], "ease": ease]]
            let valid = SceneEase(rawValue: ease) != nil
            try check([particle], extra: ["camera": [keyframe]], accepts: valid)
            try check([particle.merging(["anim": anim]) { _, new in new }], accepts: valid)
        }
        for label in SceneLabel.allCases.map(\.rawValue) + ["inventedLabel"] {
            let text: [String: Any] = ["kind": "text", "id": "label", "x": 0.5, "y": 0.5, "size": 0.1,
                                       "color": "#ABCDEF", "slot": ["slot": "label", "name": label]]
            try check([text], accepts: SceneLabel(rawValue: label) != nil)
        }
    }

    @Test("validator boundaries not expressible in the schema are explicit in stdin")
    func numericLimitsMatchSpec() throws {
        let text = SceneSchema.specText
        let rect: [String: Any] = ["id": "box", "kind": "rect", "x": 0, "y": 0, "w": 1, "h": 1, "fill": "#ABCDEF"]
        let particle: [String: Any] = ["id": "dust", "kind": "particles", "seed": 3, "count": 1,
                                       "x": 0, "y": 0, "w": 1, "h": 1, "size": 0.01, "color": "#ABCDEF"]
        let title: [String: Any] = ["id": "title", "kind": "text", "x": 0, "y": 0, "size": 0.01,
                                    "slot": ["slot": "productName"], "color": "#ABCDEF"]
        func check(_ field: String, in node: [String: Any], allowed: [Double], refused: [Double], spec: String) throws {
            #expect(text.contains(spec), "stdin missing \(spec)")
            for (values, valid) in [(allowed, true), (refused, false)] {
                for value in values {
                    let changed = node.merging([field: value]) { _, new in new }
                    let bytes = try JSONSerialization.data(withJSONObject: ["version": 1, "style": "flat", "nodes": [changed]])
                    let report = SceneValidator.validate(bytes)
                    if valid { #expect(report.isPass, "\(field)=\(value): \(report.issues)") }
                    else { #expect(report.issues.contains { $0.reason == .outOfRange && $0.path == "nodes[0].\(field)" }) }
                }
            }
        }
        try check("x", in: rect, allowed: [-2, 3], refused: [-2.001, 3.001], spec: "coordinates: -2.0..3.0")
        try check("w", in: rect, allowed: [0.001, 4], refused: [0, 4.001], spec: "w/h/rx/ry: 0 < value <= 4.0")
        try check("radius", in: rect, allowed: [0, 4], refused: [-0.001, 4.001], spec: "radius: 0..4.0")
        try check("strokeW", in: rect, allowed: [0, 0.05], refused: [-0.001, 0.051], spec: "strokeW: 0.0..0.05")
        try check("depth", in: rect, allowed: [0, 1], refused: [-0.001, 1.001], spec: "depth (0.0..1.0)")
        try check("size", in: particle, allowed: [0.001, 0.08], refused: [0, 0.081], spec: "size (0 < value <= 0.08 of width)")
        try check("size", in: title, allowed: [0.01, 0.2], refused: [0.009, 0.201], spec: "size (0.01..0.2 of width)")
        try check("count", in: particle, allowed: [0, 2000], refused: [-1], spec: "integer 0..2000; max 2000 total")
        for limit in ["0..32 entries", "1..400 nodes", "1..32 ASCII", "3..256 pairs", "1..64 commands",
                      "1..128 strings", "each 1..128 characters", "<=8000 total points", "<=20000 grid cells total",
                      "0..6 effects", "65536 bytes", "<=140 characters", "0..16 keyframes", "Scale: 0.5..3.0",
                      "x/y: -1.0..1.0", "t strictly increases within 0.0..1.0", "0..8 tracks", "2..16 [t,value] pairs",
                      "opacity: 0.0..1.0", "amount 0..1.0", "integer levels 2..16", "[54,96], [108,192], [135,240], [216,384]"] {
            #expect(text.contains(limit), "stdin missing \(limit)")
        }
    }

    @Test("render guidance distinguishes structural maxima from actual cost")
    func costGuidanceMatchesGate() {
        let text = SceneSchema.specText
        #expect(text.contains("\(SceneCost.nodeBudgetMilliseconds) ms per node"))
        #expect(text.contains("\(SceneCost.frameBudgetMilliseconds) ms per frame after the \(SceneCost.frameSafetyFactor)x safety factor"))
        let effects = SceneEffect.Kind.allCases.map { SceneEffect(kind: $0, amount: $0 == .posterize ? nil : 0.01,
                                                                 levels: $0 == .posterize ? 2 : nil) }
        for effect in effects {
            #expect(text.contains("\(effect.kind.rawValue) \(SceneCost.effectCost(effect)) ms"))
        }
        let nodes = [SceneNode(id: "background", kind: .rect, x: 0, y: 0, w: 1, h: 1, fill: "#ABCDEF")]
        let expensive = SceneV1(style: .flat, nodes: nodes, effects: effects + [.init(kind: .grain, amount: 0.01)])
        let simple = SceneV1(style: .flat, nodes: nodes, effects: [.init(kind: .scanlines, amount: 0.1)])
        #expect(SceneValidator.validate(expensive).isPass)
        #expect(!SceneCost.estimate(expensive).withinBudget)
        #expect(SceneCost.estimate(simple).withinBudget)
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
