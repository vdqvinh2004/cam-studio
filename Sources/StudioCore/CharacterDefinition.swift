import Foundation

/// Shipped original base character (OD-1: CamStudio's own procedural art, no third-party source).
/// Its poses and expressions are the only names a scene may use; proportions and palette are bounded here.
public struct CharacterBase: Equatable, Sendable {
    public let id: String
    public let proportions: [String: ClosedRange<Double>]
    public let paletteSlots: [String]
    public let outfit: [String: [String]]
    public let poses: [String]
    public let expressions: [String]

    public static let host = CharacterBase(
        id: "host-v1",
        proportions: ["headScale": 0.9...1.1, "legLength": 0.9...1.1, "shoulderWidth": 0.9...1.1],
        paletteSlots: ["accent", "hair", "skin", "top", "trousers"],
        outfit: ["bottom": ["skirt", "trousers"], "top": ["apron", "jacket", "tee"]],
        poses: ["carry", "idle", "point", "sit", "think", "walk"],
        expressions: ["focused", "happy", "neutral", "sad", "surprised"]
    )

    public static func named(_ id: String) -> CharacterBase? { id == host.id ? host : nil }
}

/// A parametric character: approved choices only. The model never draws a character.
public struct CharacterDefinition: Codable, Equatable, Sendable {
    public let name: String
    public let base: String
    public let proportions: [String: Double]
    public let palette: [String: String]
    public let outfit: [String: String]
    public let poses: [String]
    public let expressions: [String]

    public init(name: String, base: String, proportions: [String: Double], palette: [String: String],
                outfit: [String: String], poses: [String], expressions: [String]) {
        self.name = name
        self.base = base
        self.proportions = proportions
        self.palette = palette
        self.outfit = outfit
        self.poses = poses
        self.expressions = expressions
    }

    public func validate() throws {
        guard (1...32).contains(name.utf8.count), name.utf8.allSatisfy({
            (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95
        }) else { throw CanonError.invalidFact }
        guard let base = CharacterBase.named(base) else { throw CanonError.invalidReference }
        guard Set(proportions.keys) == Set(base.proportions.keys),
              proportions.allSatisfy({ base.proportions[$0.key]?.contains($0.value) == true }) else { throw CanonError.invalidFact }
        guard Set(palette.keys) == Set(base.paletteSlots),
              palette.values.allSatisfy(Self.isHexColour) else { throw CanonError.invalidFact }
        guard Set(outfit.keys) == Set(base.outfit.keys),
              outfit.allSatisfy({ base.outfit[$0.key]?.contains($0.value) == true }) else { throw CanonError.invalidFact }
        try Self.checkSubset(poses, of: base.poses)
        try Self.checkSubset(expressions, of: base.expressions)
    }

    /// Canonical lists: non-empty, sorted, unique, and drawn only from the base's set.
    private static func checkSubset(_ values: [String], of allowed: [String]) throws {
        guard !values.isEmpty, values == values.sorted(), Set(values).count == values.count,
              values.allSatisfy(allowed.contains) else { throw CanonError.invalidFact }
    }

    private static func isHexColour(_ text: String) -> Bool {
        let bytes = Array(text.utf8)
        return bytes.count == 7 && bytes[0] == 35 && bytes.dropFirst().allSatisfy {
            (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
        }
    }
}

/// A scene's reference to an approved character. Only name, pose, expression and placement are accepted;
/// any trait key (palette, outfit, proportions, base) is refused at decode time.
public struct CharacterReference: Equatable, Sendable {
    public let ref: String
    public let pose: String
    public let expression: String
    public let x: Double
    public let y: Double
    public let size: Double

    public init(ref: String, pose: String, expression: String, x: Double, y: Double, size: Double) {
        self.ref = ref
        self.pose = pose
        self.expression = expression
        self.x = x
        self.y = y
        self.size = size
    }

    /// Refuses a missing name, a pose or expression the approved character does not have, and bad placement.
    public func validate(in canon: ApprovedCanon) throws {
        guard let character = canon.characters[ref] else { throw CanonError.invalidReference }
        guard character.poses.contains(pose), character.expressions.contains(expression) else {
            throw CanonError.invalidReference
        }
        guard [x, y].allSatisfy({ $0.isFinite && (-2...3).contains($0) }), size.isFinite, (0...4).contains(size), size > 0 else {
            throw CanonError.invalidFact
        }
    }
}

extension CharacterReference: Codable {
    private struct AnyKey: CodingKey {
        let stringValue: String
        let intValue: Int? = nil
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    private static let allowedKeys: Set<String> = ["ref", "pose", "expression", "x", "y", "size"]

    public init(from decoder: any Decoder) throws {
        let keys = try decoder.container(keyedBy: AnyKey.self)
        guard keys.allKeys.allSatisfy({ Self.allowedKeys.contains($0.stringValue) }) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "unknown or trait key in character reference"))
        }
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        ref = try fields.decode(String.self, forKey: .ref)
        pose = try fields.decode(String.self, forKey: .pose)
        expression = try fields.decode(String.self, forKey: .expression)
        x = try fields.decode(Double.self, forKey: .x)
        y = try fields.decode(Double.self, forKey: .y)
        size = try fields.decode(Double.self, forKey: .size)
    }

    public func encode(to encoder: any Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(ref, forKey: .ref)
        try fields.encode(pose, forKey: .pose)
        try fields.encode(expression, forKey: .expression)
        try fields.encode(x, forKey: .x)
        try fields.encode(y, forKey: .y)
        try fields.encode(size, forKey: .size)
    }

    private enum CodingKeys: String, CodingKey { case ref, pose, expression, x, y, size }
}
