import Foundation

/// Closed refusal reasons for scene decoding and validation (contracts/scene-schema.md).
public enum SceneRefusalReason: String, Codable, CaseIterable, Sendable {
    case unsupportedVersion, unknownKey, unknownKind, badNumber, outOfRange, badColor, duplicateID
    case badReference, textSource, tooManyNodes, pathTooLong, tooManyPoints, gridTooLarge
    case tooManyParticles, tooManyEffects, sceneTooLarge, textTooLong, badKeyframe
    case costOverBudget, deadlineExceeded, styleNotReleased
}

/// A strict scene decoding refusal with the offending path (for example `nodes[3].d`).
public struct SceneDecodeError: Error, Equatable, Sendable, CustomStringConvertible {
    public let reason: SceneRefusalReason
    public let path: String
    public let detail: String

    public init(reason: SceneRefusalReason, path: String, detail: String = "") {
        self.reason = reason
        self.path = path
        self.detail = detail
    }

    public var description: String {
        detail.isEmpty ? "\(reason.rawValue) at \(path)" : "\(reason.rawValue) at \(path): \(detail)"
    }
}

/// Limits and allowances for SceneV1 (data-model.md, contracts/scene-schema.md, R-03).
public enum SceneLimits {
    public static let supportedVersion = 1
    public static let maxCanonicalBytes = 64 * 1024
    public static let maxInputBytes = 256 * 1024
    public static let maxJSONDepth = 32
    public static let minNodes = 1
    public static let maxNodes = 400
    public static let maxPalette = 32
    static let maxNodeIDBytes = 32
    static let unitInterval = 0.0...1.0
    static let cameraOffset = -1.0...1.0
    public static let maxPathCommands = 64
    public static let minPolyPoints = 3
    public static let maxPolyPoints = 256
    public static let maxPointsPerScene = 8_000
    public static let maxGridSide = 128
    public static let maxGridCellsPerScene = 20_000
    public static let maxParticlesPerScene = 2_000
    public static let maxParticleSize = 0.08
    public static let maxEffects = 6
    public static let maxTextCharacters = 140
    public static let minTextSize = 0.01
    public static let maxTextSize = 0.2
    public static let maxCameraKeyframes = 16
    public static let minCameraScale = 0.5
    public static let maxCameraScale = 3.0
    public static let maxAnimTracks = 8
    public static let minAnimKeys = 2
    public static let maxAnimKeys = 16
    public static let minDepth = 0.0
    public static let maxDepth = 1.0
    public static let minCoordinate = -2.0
    public static let maxCoordinate = 3.0
    public static let maxSize = 4.0
    public static let minStrokeWidth = 0.0
    public static let maxStrokeWidth = 0.05
    public static let maxEffectAmount = 1.0
    public static let minPosterizeLevels = 2
    public static let maxPosterizeLevels = 16
    public static let maxNodeCostMs = 250.0
    public static let maxFrameCostMs = 400.0
    public static let maxShotSeconds = 90.0
    public static let nodeHardLimitSeconds = 1.0
    public static let frameHardLimitSeconds = 5.0
    public static let shotHardLimitSeconds = 90.0
    public static let allowedLowres: [[Int]] = [[54, 96], [108, 192], [135, 240], [216, 384]]
}

public enum SceneStyle: String, Codable, CaseIterable, Sendable {
    case pixel, flat, motion, review
}

public enum SceneEase: String, Codable, CaseIterable, Sendable {
    case linear, easeIn = "in", out, inOut
}

public enum SceneTextAlign: String, Codable, CaseIterable, Sendable {
    case left, center, right
}

public enum SceneTextWeight: String, Codable, CaseIterable, Sendable {
    case regular, bold
}

public enum SceneImageFit: String, Codable, CaseIterable, Sendable {
    case cover, contain
}

/// The seeded scatter pattern from the reference renderer. Omission uses the same pattern.
public enum SceneParticlePreset: String, Codable, CaseIterable, Sendable {
    case scatter
}

public struct SceneBackground: Equatable, Sendable {
    public static let black = SceneBackground(top: "#000000", bottom: "#000000")

    public let top: String
    public let bottom: String

    public init(top: String = "#000000", bottom: String = "#000000") {
        self.top = top
        self.bottom = bottom
    }
}

public struct SceneCameraKeyframe: Equatable, Sendable {
    public let t: Double
    public let scale: Double
    public let x: Double
    public let y: Double
    public let ease: SceneEase

    public init(t: Double, scale: Double = 1, x: Double = 0, y: Double = 0, ease: SceneEase = .linear) {
        self.t = t
        self.scale = scale
        self.x = x
        self.y = y
        self.ease = ease
    }
}

public struct SceneEffect: Equatable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case vignette, grain, scanlines, bloom, posterize
    }

    public let kind: Kind
    public let amount: Double?
    public let levels: Int?

    public init(kind: Kind, amount: Double? = nil, levels: Int? = nil) {
        self.kind = kind
        self.amount = amount
        self.levels = levels
    }
}

public struct ScenePoint: Equatable, Sendable {
    public let x: Double
    public let y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

public enum ScenePathCommand: Equatable, Sendable {
    case move(ScenePoint)
    case line(ScenePoint)
    case quad(ScenePoint, ScenePoint)
    case curve(ScenePoint, ScenePoint, ScenePoint)
    case close
}

public enum SceneTextSlot: Equatable, Sendable {
    case productName
    case line(String)
    case fact(String)
    case label(String)
}

public enum SceneAnimationValue: Equatable, Sendable {
    case number(Double)
    case color(String)
}

public struct SceneAnimationKey: Equatable, Sendable {
    public let t: Double
    public let value: SceneAnimationValue

    public init(t: Double, value: SceneAnimationValue) {
        self.t = t
        self.value = value
    }
}

public struct SceneAnimationTrack: Equatable, Sendable {
    public let prop: String
    public let keys: [SceneAnimationKey]
    public let ease: SceneEase

    public init(prop: String, keys: [SceneAnimationKey], ease: SceneEase = .linear) {
        self.prop = prop
        self.keys = keys
        self.ease = ease
    }
}

public struct SceneNode: Equatable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case rect, gradient, ellipse, poly, path, text, pixelGrid, particles, image, character

        static let commonAnimationProperties = ["opacity", "rotation", "scale"]

        var animationProperties: [String] {
            let specific: [String]
            switch self {
            case .rect: specific = ["x", "y", "w", "h", "size", "fill"]
            case .gradient, .particles, .image: specific = ["x", "y", "w", "h", "size"]
            case .ellipse: specific = ["cx", "cy", "rx", "ry", "size", "fill"]
            case .poly, .path: specific = ["fill"]
            case .text, .character: specific = ["x", "y", "size"]
            case .pixelGrid: specific = ["x", "y", "w", "size"]
            }
            return Self.commonAnimationProperties + specific
        }
    }

    public let id: String
    public let kind: Kind
    public let depth: Double
    public let anim: [SceneAnimationTrack]

    public let x: Double?
    public let y: Double?
    public let w: Double?
    public let h: Double?
    public let cx: Double?
    public let cy: Double?
    public let rx: Double?
    public let ry: Double?
    public let radius: Double?
    public let strokeW: Double?
    public let pts: [ScenePoint]?
    public let d: [ScenePathCommand]?
    public let slot: SceneTextSlot?
    public let size: Double?
    public let color: String?
    public let align: SceneTextAlign?
    public let weight: SceneTextWeight?
    public let rows: [String]?
    public let colors: [String: String]?
    public let preset: SceneParticlePreset?
    public let seed: Int?
    public let count: Int?
    public let fill: String?
    public let stroke: String?
    public let top: String?
    public let bottom: String?
    public let assetDigest: String?
    public let fit: SceneImageFit?
    public let ref: String?
    public let pose: String?
    public let expression: String?

    public init(id: String, kind: Kind, depth: Double = 0, anim: [SceneAnimationTrack] = [],
                x: Double? = nil, y: Double? = nil, w: Double? = nil, h: Double? = nil,
                cx: Double? = nil, cy: Double? = nil, rx: Double? = nil, ry: Double? = nil,
                radius: Double? = nil, strokeW: Double? = nil, pts: [ScenePoint]? = nil,
                d: [ScenePathCommand]? = nil, slot: SceneTextSlot? = nil, size: Double? = nil,
                color: String? = nil, align: SceneTextAlign? = nil, weight: SceneTextWeight? = nil,
                rows: [String]? = nil, colors: [String: String]? = nil, preset: SceneParticlePreset? = nil,
                seed: Int? = nil, count: Int? = nil, fill: String? = nil, stroke: String? = nil,
                top: String? = nil, bottom: String? = nil, assetDigest: String? = nil,
                fit: SceneImageFit? = nil, ref: String? = nil, pose: String? = nil,
                expression: String? = nil) {
        self.id = id
        self.kind = kind
        self.depth = depth
        self.anim = anim
        self.x = x
        self.y = y
        self.w = w
        self.h = h
        self.cx = cx
        self.cy = cy
        self.rx = rx
        self.ry = ry
        self.radius = radius
        self.strokeW = strokeW
        self.pts = pts
        self.d = d
        self.slot = slot
        self.size = size
        self.color = color
        self.align = align
        self.weight = weight
        self.rows = rows?.map(\.precomposedStringWithCanonicalMapping)
        self.colors = colors.map { Dictionary(uniqueKeysWithValues: $0.map { ($0.key.precomposedStringWithCanonicalMapping, $0.value) }) }
        self.preset = preset
        self.seed = seed
        self.count = count
        self.fill = fill
        self.stroke = stroke
        self.top = top
        self.bottom = bottom
        self.assetDigest = assetDigest
        self.fit = fit
        self.ref = ref
        self.pose = pose
        self.expression = expression
    }
}

public struct SceneV1: Equatable, Sendable {
    public let version: Int
    public let style: SceneStyle
    public let palette: [String]
    public let background: SceneBackground
    public let lowres: [Int]?
    public let nodes: [SceneNode]
    public let camera: [SceneCameraKeyframe]
    public let effects: [SceneEffect]

    public init(version: Int = 1, style: SceneStyle, palette: [String] = [],
                background: SceneBackground = .black, lowres: [Int]? = nil,
                nodes: [SceneNode], camera: [SceneCameraKeyframe] = [],
                effects: [SceneEffect] = []) {
        self.version = version
        self.style = style
        self.palette = palette
        self.background = background
        self.lowres = lowres
        self.nodes = nodes
        self.camera = camera
        self.effects = effects
    }

    /// Sorted-key, compact UTF-8 JSON used for identity and diff, with one canonical form per value.
    public var canonicalBytes: Data {
        var output = Data()
        SceneCanonical.append(canonicalValue(), to: &output)
        return output
    }

    /// Projects normalized camera times onto distinct shot-local frames. Collisions are pushed
    /// forward, or pulled back before the last frame, so every derived key has a strictly increasing
    /// frame. The source `camera` track stays unchanged for time-based sampling.
    public func cameraKeyframes(frameCount: Int) -> [CameraKeyframe] {
        guard frameCount > 0, !camera.isEmpty, camera.count <= frameCount else { return [] }
        let last = frameCount - 1
        var frames = camera.map { keyframe in
            min(last, max(0, Int((keyframe.t * Double(last)).rounded())))
        }
        for index in 1..<frames.count {
            frames[index] = max(frames[index], frames[index - 1] + 1)
        }
        if frames[frames.count - 1] > last {
            frames[frames.count - 1] = last
            for index in stride(from: frames.count - 2, through: 0, by: -1) {
                frames[index] = min(frames[index], frames[index + 1] - 1)
            }
        }
        return zip(camera, frames).map { keyframe, frame in
            CameraKeyframe(frame: frame, scale: keyframe.scale, x: keyframe.x, y: keyframe.y)
        }
    }

    /// Strict decode with a refusal reason and field path for non-finite JSON numbers.
    public static func decode(_ data: Data) throws -> SceneV1 {
        let scene = try build(from: SceneJSONParser.parse(data).value)
        guard scene.canonicalBytes.count <= SceneLimits.maxCanonicalBytes else {
            throw SceneDecodeError(reason: .sceneTooLarge, path: "nodes")
        }
        return scene
    }

    public init(data: Data) throws {
        self = try Self.decode(data)
    }

    /// Apply the bounded strict JSON parser before another decoder can discard duplicate keys.
    package static func preflightJSON(_ data: Data, maxBytes: Int) throws {
        _ = try SceneJSONParser.parse(data, maxBytes: maxBytes)
    }

    /// Preflight the package before Codable loses duplicate keys and report number spellings.
    @discardableResult
    package static func scanEpisodeJSON(_ data: Data, maxBytes: Int) throws -> [Int: Range<Int>] {
        try SceneJSONParser.parse(data, maxBytes: maxBytes, scanEpisode: true).reportRanges
    }
}

public typealias Scene = SceneV1

extension SceneV1 {
    public typealias Node = SceneNode
}

// MARK: - Codable

extension SceneV1: Codable {
    public init(from decoder: any Decoder) throws {
        let value = try SceneJSONValue(from: decoder)
        self = try Self.build(from: value)
        guard canonicalBytes.count <= SceneLimits.maxCanonicalBytes else {
            throw SceneDecodeError(reason: .sceneTooLarge, path: "nodes")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        guard canonicalBytes.count <= SceneLimits.maxCanonicalBytes else {
            throw SceneDecodeError(reason: .sceneTooLarge, path: "nodes")
        }
        try canonicalValue().encode(to: encoder)
    }
}

// MARK: - Canonical JSON

private enum SceneCanonical {
    static func append(_ value: SceneJSONValue, to output: inout Data) {
        switch value {
        case .null:
            output.append(contentsOf: "null".utf8)
        case let .bool(flag):
            output.append(contentsOf: (flag ? "true" : "false").utf8)
        case let .integer(value):
            output.append(contentsOf: String(value).utf8)
        case let .number(number):
            output.append(contentsOf: numberText(number).utf8)
        case let .string(text):
            appendString(text, to: &output)
        case let .array(values):
            output.append(0x5B)
            for (index, item) in values.enumerated() {
                if index > 0 { output.append(0x2C) }
                append(item, to: &output)
            }
            output.append(0x5D)
        case let .object(fields):
            output.append(0x7B)
            let keys = fields.keys.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
            for (index, key) in keys.enumerated() {
                if index > 0 { output.append(0x2C) }
                appendString(key, to: &output)
                output.append(0x3A)
                append(fields[key] ?? .null, to: &output)
            }
            output.append(0x7D)
        }
    }

    private static func numberText(_ value: Double) -> String {
        guard value.isFinite else { return "0" }
        if value == 0 { return "0" }
        if value == value.rounded(), abs(value) <= 9_007_199_254_740_992 {
            return String(Int64(value))
        }
        return String(value)
    }

    private static func appendString(_ text: String, to output: inout Data) {
        output.append(0x22)
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x22: output.append(contentsOf: "\\\"".utf8)
            case 0x5C: output.append(contentsOf: "\\\\".utf8)
            case 0x08: output.append(contentsOf: "\\b".utf8)
            case 0x0C: output.append(contentsOf: "\\f".utf8)
            case 0x0A: output.append(contentsOf: "\\n".utf8)
            case 0x0D: output.append(contentsOf: "\\r".utf8)
            case 0x09: output.append(contentsOf: "\\t".utf8)
            case 0..<0x20:
                output.append(contentsOf: String(format: "\\u%04x", scalar.value).utf8)
            default:
                output.append(contentsOf: String(scalar).utf8)
            }
        }
        output.append(0x22)
    }
}

extension SceneBackground {
    fileprivate var canonicalValue: SceneJSONValue {
        .object(["top": .string(top), "bottom": .string(bottom)])
    }
}

extension SceneCameraKeyframe {
    fileprivate var canonicalValue: SceneJSONValue {
        .object([
            "t": .number(t), "scale": .number(scale), "x": .number(x), "y": .number(y),
            "ease": .string(ease.rawValue),
        ])
    }
}

extension SceneEffect {
    fileprivate var canonicalValue: SceneJSONValue {
        var fields: [String: SceneJSONValue] = ["kind": .string(kind.rawValue)]
        if let amount { fields["amount"] = .number(amount) }
        if let levels { fields["levels"] = .number(Double(levels)) }
        return .object(fields)
    }
}

extension SceneTextSlot {
    fileprivate var canonicalValue: SceneJSONValue {
        switch self {
        case .productName: .object(["slot": .string("productName")])
        case let .line(id): .object(["slot": .string("line"), "id": .string(id)])
        case let .fact(id): .object(["slot": .string("fact"), "id": .string(id)])
        case let .label(name): .object(["slot": .string("label"), "name": .string(name)])
        }
    }
}

extension SceneAnimationValue {
    fileprivate var canonicalValue: SceneJSONValue {
        switch self {
        case let .number(value): .number(value)
        case let .color(color): .string(color)
        }
    }
}

extension SceneAnimationKey {
    fileprivate var canonicalValue: SceneJSONValue {
        .array([.number(t), value.canonicalValue])
    }
}

extension SceneAnimationTrack {
    fileprivate var canonicalValue: SceneJSONValue {
        .object([
            "prop": .string(prop),
            "keys": .array(keys.map(\.canonicalValue)),
            "ease": .string(ease.rawValue),
        ])
    }
}

extension ScenePoint {
    fileprivate var canonicalValue: SceneJSONValue {
        .array([.number(x), .number(y)])
    }
}

extension ScenePathCommand {
    fileprivate var canonicalValue: SceneJSONValue {
        switch self {
        case let .move(point): .array([.string("M"), .number(point.x), .number(point.y)])
        case let .line(point): .array([.string("L"), .number(point.x), .number(point.y)])
        case let .quad(control, point):
            .array([.string("Q"), .number(control.x), .number(control.y), .number(point.x), .number(point.y)])
        case let .curve(c1, c2, point):
            .array([.string("C"), .number(c1.x), .number(c1.y), .number(c2.x), .number(c2.y),
                    .number(point.x), .number(point.y)])
        case .close:
            .array([.string("Z")])
        }
    }
}

extension SceneNode {
    fileprivate var canonicalValue: SceneJSONValue {
        var fields: [String: SceneJSONValue] = [
            "id": .string(id),
            "kind": .string(kind.rawValue),
            "depth": .number(depth),
            "anim": .array(anim.map(\.canonicalValue)),
        ]
        func put(_ key: String, _ value: SceneJSONValue?) {
            if let value { fields[key] = value }
        }
        put("x", x.map { .number($0) })
        put("y", y.map { .number($0) })
        put("w", w.map { .number($0) })
        put("h", h.map { .number($0) })
        put("cx", cx.map { .number($0) })
        put("cy", cy.map { .number($0) })
        put("rx", rx.map { .number($0) })
        put("ry", ry.map { .number($0) })
        put("radius", radius.map { .number($0) })
        put("strokeW", strokeW.map { .number($0) })
        put("pts", pts.map { .array($0.map(\.canonicalValue)) })
        put("d", d.map { .array($0.map(\.canonicalValue)) })
        put("slot", slot?.canonicalValue)
        put("size", size.map { .number($0) })
        put("color", color.map { .string($0) })
        put("align", align.map { .string($0.rawValue) })
        put("weight", weight.map { .string($0.rawValue) })
        put("rows", rows.map { .array($0.map { .string($0) }) })
        put("colors", colors.map { .object($0.mapValues { .string($0) }) })
        put("preset", preset.map { .string($0.rawValue) })
        put("seed", seed.map { .integer($0) })
        put("count", count.map { .number(Double($0)) })
        put("fill", fill.map { .string($0) })
        put("stroke", stroke.map { .string($0) })
        put("top", top.map { .string($0) })
        put("bottom", bottom.map { .string($0) })
        put("assetDigest", assetDigest.map { .string($0) })
        put("fit", fit.map { .string($0.rawValue) })
        put("ref", ref.map { .string($0) })
        put("pose", pose.map { .string($0) })
        put("expression", expression.map { .string($0) })
        return .object(fields)
    }
}

extension SceneV1 {
    fileprivate func canonicalValue() -> SceneJSONValue {
        var fields: [String: SceneJSONValue] = [
            "version": .number(Double(version)),
            "style": .string(style.rawValue),
            "palette": .array(palette.map { .string($0) }),
            "background": background.canonicalValue,
            "nodes": .array(nodes.map(\.canonicalValue)),
            "camera": .array(camera.map(\.canonicalValue)),
            "effects": .array(effects.map(\.canonicalValue)),
        ]
        if let lowres {
            fields["lowres"] = .array(lowres.map { .number(Double($0)) })
        }
        return .object(fields)
    }
}

// MARK: - JSON value, parser and strict builder

private enum SceneJSONValue: Equatable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case integer(Int)
    case string(String)
    case array([SceneJSONValue])
    case object([String: SceneJSONValue])
}

extension SceneJSONValue: Codable {
    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null }
        else if let flag = try? container.decode(Bool.self) { self = .bool(flag) }
        else if let value = try? container.decode(Int.self) { self = .integer(value) }
        else if let value = try? container.decode(Double.self) { self = .number(value) }
        else if let text = try? container.decode(String.self) { self = .string(text) }
        else if let array = try? container.decode([Self].self) { self = .array(array) }
        else { self = .object(try container.decode([String: Self].self)) }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case let .bool(value): try container.encode(value)
        case let .integer(value): try container.encode(value)
        case let .number(value): try container.encode(value)
        case let .string(value): try container.encode(value)
        case let .array(value): try container.encode(value)
        case let .object(value): try container.encode(value)
        }
    }
}

private struct SceneJSONParser {
    // Keys and array elements are distinct; the dotted diagnostic path is for display only.
    private enum EpisodeLocation {
        case root, shots, shot(Int), visual, layers, layer, scene, sceneValue, report(Int), reportChild

        func member(_ key: String) -> Self? {
            switch (self, key) {
            case (.root, "shots"): .shots
            case (.shot, "visual"): .visual
            case let (.shot(index), "sceneValidation"): .report(index)
            case (.visual, "layers"): .layers
            case (.layer, "scene"): .scene
            case (.scene, "_0"): .sceneValue
            case (.report, _), (.reportChild, _): .reportChild
            default: nil
            }
        }

        func element(_ index: Int) -> Self? {
            switch self {
            case .shots: .shot(index)
            case .layers: .layer
            case .report, .reportChild: .reportChild
            default: nil
            }
        }

        var isReport: Bool {
            switch self {
            case .report, .reportChild: true
            default: false
            }
        }
    }

    private let bytes: [UInt8]
    private var index = 0
    private var reportRanges: [Int: Range<Int>] = [:]

    static func parse(_ data: Data, maxBytes: Int = SceneLimits.maxInputBytes,
                      scanEpisode: Bool = false) throws -> (value: SceneJSONValue, reportRanges: [Int: Range<Int>]) {
        guard data.count <= maxBytes else {
            throw SceneDecodeError(reason: .sceneTooLarge, path: "nodes")
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw SceneDecodeError(reason: .unknownKey, path: "", detail: "JSON is not UTF-8")
        }
        var parser = SceneJSONParser(bytes: Array(text.utf8))
        parser.skipWhitespace()
        let value = try parser.parseValue(path: "", depth: 0, location: scanEpisode ? .root : nil)
        parser.skipWhitespace()
        guard parser.index == parser.bytes.count else {
            throw SceneDecodeError(reason: .unknownKey, path: "", detail: "trailing JSON content")
        }
        // Map ranges back to the original input if UTF-8 decoding skipped a BOM.
        let prefix = data.count - parser.bytes.count
        return (value, parser.reportRanges.mapValues { ($0.lowerBound + prefix)..<($0.upperBound + prefix) })
    }

    private mutating func skipWhitespace() {
        while index < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[index]) {
            index += 1
        }
    }

    private mutating func parseValue(path: String, depth: Int, location: EpisodeLocation?) throws -> SceneJSONValue {
        guard depth <= SceneLimits.maxJSONDepth else {
            throw SceneDecodeError(reason: .sceneTooLarge, path: path, detail: "JSON nesting limit exceeded")
        }
        skipWhitespace()
        guard index < bytes.count else {
            throw SceneDecodeError(reason: .unknownKey, path: path, detail: "unexpected end of JSON")
        }
        let start = index
        let value: SceneJSONValue
        switch bytes[index] {
        case 0x7B: value = try parseObject(path: path, depth: depth, location: location)
        case 0x5B: value = try parseArray(path: path, depth: depth, location: location)
        case 0x22: value = .string(try parseString(path: path))
        case 0x74: try expectLiteral("true", path: path); value = .bool(true)
        case 0x66: try expectLiteral("false", path: path); value = .bool(false)
        case 0x6E: try expectLiteral("null", path: path); value = .null
        default: value = try parseNumber(path: path, opaque: location?.isReport == true)
        }
        switch location {
        case .sceneValue: _ = try SceneV1.decode(Data(bytes[start..<index]))
        case let .report(shot): reportRanges[shot] = start..<index
        default: break
        }
        return value
    }

    private mutating func expectLiteral(_ literal: String, path: String) throws {
        let expected = Array(literal.utf8)
        guard index + expected.count <= bytes.count,
              Array(bytes[index..<(index + expected.count)]) == expected else {
            throw SceneDecodeError(reason: .unknownKey, path: path, detail: "invalid JSON literal")
        }
        index += expected.count
    }

    private mutating func parseObject(path: String, depth: Int, location: EpisodeLocation?) throws -> SceneJSONValue {
        index += 1
        var result: [String: SceneJSONValue] = [:]
        skipWhitespace()
        if index < bytes.count, bytes[index] == 0x7D {
            index += 1
            return .object(result)
        }
        while true {
            skipWhitespace()
            guard index < bytes.count, bytes[index] == 0x22 else {
                throw SceneDecodeError(reason: .unknownKey, path: path, detail: "object key is not a string")
            }
            let key = try parseString(path: path)
            skipWhitespace()
            guard index < bytes.count, bytes[index] == 0x3A else {
                throw SceneDecodeError(reason: .unknownKey, path: path, detail: "missing colon")
            }
            index += 1
            let childPath = path.isEmpty ? key : "\(path).\(key)"
            guard result[key] == nil else {
                throw SceneDecodeError(reason: .unknownKey, path: childPath, detail: "duplicate object member")
            }
            result[key] = try parseValue(path: childPath, depth: depth + 1, location: location?.member(key))
            skipWhitespace()
            guard index < bytes.count else {
                throw SceneDecodeError(reason: .unknownKey, path: path, detail: "unterminated object")
            }
            if bytes[index] == 0x2C {
                index += 1
                continue
            }
            if bytes[index] == 0x7D {
                index += 1
                return .object(result)
            }
            throw SceneDecodeError(reason: .unknownKey, path: path, detail: "invalid object separator")
        }
    }

    private mutating func parseArray(path: String, depth: Int, location: EpisodeLocation?) throws -> SceneJSONValue {
        index += 1
        var result: [SceneJSONValue] = []
        skipWhitespace()
        if index < bytes.count, bytes[index] == 0x5D {
            index += 1
            return .array(result)
        }
        while true {
            let childPath = "\(path)[\(result.count)]"
            result.append(try parseValue(path: childPath, depth: depth + 1, location: location?.element(result.count)))
            skipWhitespace()
            guard index < bytes.count else {
                throw SceneDecodeError(reason: .unknownKey, path: path, detail: "unterminated array")
            }
            if bytes[index] == 0x2C {
                index += 1
                continue
            }
            if bytes[index] == 0x5D {
                index += 1
                return .array(result)
            }
            throw SceneDecodeError(reason: .unknownKey, path: path, detail: "invalid array separator")
        }
    }

    private mutating func parseString(path: String) throws -> String {
        guard index < bytes.count, bytes[index] == 0x22 else {
            throw SceneDecodeError(reason: .unknownKey, path: path, detail: "expected string")
        }
        index += 1
        var output: [UInt8] = []
        while index < bytes.count {
            let byte = bytes[index]
            if byte == 0x22 {
                index += 1
                guard let text = String(bytes: output, encoding: .utf8) else {
                    throw SceneDecodeError(reason: .unknownKey, path: path, detail: "invalid UTF-8 string")
                }
                return text
            }
            if byte < 0x20 {
                throw SceneDecodeError(reason: .unknownKey, path: path, detail: "control character in string")
            }
            if byte != 0x5C {
                output.append(byte)
                index += 1
                continue
            }
            index += 1
            guard index < bytes.count else {
                throw SceneDecodeError(reason: .unknownKey, path: path, detail: "unterminated escape")
            }
            let escaped = bytes[index]
            index += 1
            switch escaped {
            case 0x22: output.append(0x22)
            case 0x5C: output.append(0x5C)
            case 0x2F: output.append(0x2F)
            case 0x62: output.append(0x08)
            case 0x66: output.append(0x0C)
            case 0x6E: output.append(0x0A)
            case 0x72: output.append(0x0D)
            case 0x74: output.append(0x09)
            case 0x75:
                let first = try parseHex4(path: path)
                var scalarValue = first
                if (0xD800...0xDBFF).contains(first) {
                    guard index + 1 < bytes.count, bytes[index] == 0x5C, bytes[index + 1] == 0x75 else {
                        throw SceneDecodeError(reason: .unknownKey, path: path, detail: "lone high surrogate")
                    }
                    index += 2
                    let second = try parseHex4(path: path)
                    guard (0xDC00...0xDFFF).contains(second) else {
                        throw SceneDecodeError(reason: .unknownKey, path: path, detail: "invalid low surrogate")
                    }
                    scalarValue = 0x10000 + ((first - 0xD800) << 10) + (second - 0xDC00)
                } else if (0xDC00...0xDFFF).contains(first) {
                    throw SceneDecodeError(reason: .unknownKey, path: path, detail: "lone low surrogate")
                }
                guard let scalar = UnicodeScalar(scalarValue) else {
                    throw SceneDecodeError(reason: .unknownKey, path: path, detail: "invalid unicode scalar")
                }
                output.append(contentsOf: String(scalar).utf8)
            default:
                throw SceneDecodeError(reason: .unknownKey, path: path, detail: "invalid escape")
            }
        }
        throw SceneDecodeError(reason: .unknownKey, path: path, detail: "unterminated string")
    }

    private mutating func parseHex4(path: String) throws -> UInt32 {
        guard index + 4 <= bytes.count else {
            throw SceneDecodeError(reason: .unknownKey, path: path, detail: "short unicode escape")
        }
        var value: UInt32 = 0
        for _ in 0..<4 {
            let byte = bytes[index]
            index += 1
            let digit: UInt32
            switch byte {
            case 0x30...0x39: digit = UInt32(byte - 0x30)
            case 0x41...0x46: digit = UInt32(byte - 0x41 + 10)
            case 0x61...0x66: digit = UInt32(byte - 0x61 + 10)
            default:
                throw SceneDecodeError(reason: .unknownKey, path: path, detail: "bad unicode escape")
            }
            value = value * 16 + digit
        }
        return value
    }

    private mutating func parseNumber(path: String, opaque: Bool) throws -> SceneJSONValue {
        let start = index
        if index < bytes.count, bytes[index] == 0x2D { index += 1 }
        guard index < bytes.count, (0x30...0x39).contains(bytes[index]) else {
            throw SceneDecodeError(reason: .badNumber, path: path, detail: "invalid number")
        }
        if bytes[index] == 0x30 {
            index += 1
            if index < bytes.count, (0x30...0x39).contains(bytes[index]) {
                throw SceneDecodeError(reason: .badNumber, path: path, detail: "leading zero")
            }
        } else {
            while index < bytes.count, (0x30...0x39).contains(bytes[index]) { index += 1 }
        }
        if index < bytes.count, bytes[index] == 0x2E {
            index += 1
            guard index < bytes.count, (0x30...0x39).contains(bytes[index]) else {
                throw SceneDecodeError(reason: .badNumber, path: path, detail: "invalid fraction")
            }
            while index < bytes.count, (0x30...0x39).contains(bytes[index]) { index += 1 }
        }
        if index < bytes.count, bytes[index] == 0x65 || bytes[index] == 0x45 {
            index += 1
            if index < bytes.count, bytes[index] == 0x2B || bytes[index] == 0x2D { index += 1 }
            guard index < bytes.count, (0x30...0x39).contains(bytes[index]) else {
                throw SceneDecodeError(reason: .badNumber, path: path, detail: "invalid exponent")
            }
            while index < bytes.count, (0x30...0x39).contains(bytes[index]) { index += 1 }
        }
        // Report bytes are preserved separately; only their JSON number syntax matters here.
        if opaque { return .null }
        let text = String(decoding: bytes[start..<index], as: UTF8.self)
        if let integer = Int(text) { return .integer(integer) }
        guard let value = Double(text), value.isFinite else {
            throw SceneDecodeError(reason: .badNumber, path: path, detail: "non-finite or invalid number")
        }
        return .number(value)
    }
}

// MARK: - Strict builder

private extension SceneV1 {
    static let topKeys: Set<String> = ["version", "style", "palette", "background", "lowres", "nodes", "camera", "effects"]
    static let nodeCommonKeys: Set<String> = ["id", "kind", "depth", "anim"]
    static let nodeKeys: [SceneNode.Kind: Set<String>] = [
        .rect: nodeCommonKeys.union(["x", "y", "w", "h", "fill", "radius", "stroke", "strokeW"]),
        .gradient: nodeCommonKeys.union(["x", "y", "w", "h", "top", "bottom"]),
        .ellipse: nodeCommonKeys.union(["cx", "cy", "rx", "ry", "fill", "stroke", "strokeW"]),
        .poly: nodeCommonKeys.union(["pts", "fill", "stroke", "strokeW"]),
        .path: nodeCommonKeys.union(["d", "fill", "stroke", "strokeW"]),
        .text: nodeCommonKeys.union(["slot", "x", "y", "size", "color", "align", "weight"]),
        .pixelGrid: nodeCommonKeys.union(["x", "y", "w", "rows", "colors"]),
        .particles: nodeCommonKeys.union(["preset", "seed", "count", "x", "y", "w", "h", "size", "color"]),
        .image: nodeCommonKeys.union(["assetDigest", "x", "y", "w", "h", "fit"]),
        .character: nodeCommonKeys.union(["ref", "pose", "expression", "x", "y", "size"]),
    ]

    static func build(from value: SceneJSONValue) throws -> SceneV1 {
        let top = try object(value, path: "")
        try checkKeys(top, allowed: topKeys, path: "")

        guard top["version"] == .integer(SceneLimits.supportedVersion) else {
            throw SceneDecodeError(reason: .unsupportedVersion, path: "version")
        }

        let style: SceneStyle = try enumField(top, key: "style", path: "", reason: .unknownKind)

        var palette: [String] = []
        if let paletteValue = top["palette"] {
            let values = try array(paletteValue, path: "palette")
            for (index, item) in values.enumerated() {
                let path = "palette[\(index)]"
                guard case let .string(color) = item, isHexColor(color) else {
                    throw SceneDecodeError(reason: .badColor, path: path)
                }
                palette.append(color)
            }
        }

        var background = SceneBackground.black
        if let backgroundValue = top["background"] {
            let fields = try object(backgroundValue, path: "background")
            try checkKeys(fields, allowed: ["top", "bottom"], path: "background")
            let topColor = try colorField(fields, key: "top", path: "background", required: false) ?? "#000000"
            let bottomColor = try colorField(fields, key: "bottom", path: "background", required: false) ?? "#000000"
            background = SceneBackground(top: topColor, bottom: bottomColor)
        }

        var lowres: [Int]?
        if let lowresValue = top["lowres"] {
            let values = try array(lowresValue, path: "lowres")
            var size: [Int] = []
            for (index, item) in values.enumerated() {
                size.append(try integerValue(item, path: "lowres[\(index)]"))
            }
            lowres = size
        }

        guard let nodesValue = top["nodes"] else {
            throw SceneDecodeError(reason: .unknownKey, path: "nodes", detail: "missing nodes")
        }
        let nodeValues = try array(nodesValue, path: "nodes")
        var nodes: [SceneNode] = []
        var seenIDs: Set<String> = []
        for (index, item) in nodeValues.enumerated() {
            let node = try decodeNode(item, path: "nodes[\(index)]")
            guard seenIDs.insert(node.id).inserted else {
                throw SceneDecodeError(reason: .duplicateID, path: "nodes[\(index)].id")
            }
            nodes.append(node)
        }

        var camera: [SceneCameraKeyframe] = []
        if let cameraValue = top["camera"] {
            let values = try array(cameraValue, path: "camera")
            for (index, item) in values.enumerated() {
                camera.append(try decodeCamera(item, path: "camera[\(index)]"))
            }
        }

        var effects: [SceneEffect] = []
        if let effectsValue = top["effects"] {
            let values = try array(effectsValue, path: "effects")
            for (index, item) in values.enumerated() {
                effects.append(try decodeEffect(item, path: "effects[\(index)]"))
            }
        }

        return SceneV1(version: SceneLimits.supportedVersion, style: style, palette: palette,
                       background: background, lowres: lowres, nodes: nodes, camera: camera,
                       effects: effects)
    }

    static func decodeNode(_ value: SceneJSONValue, path: String) throws -> SceneNode {
        let fields = try object(value, path: path)
        guard let kindValue = fields["kind"], case let .string(kindString) = kindValue,
              let kind = SceneNode.Kind(rawValue: kindString) else {
            throw SceneDecodeError(reason: .unknownKind, path: "\(path).kind")
        }
        guard let allowed = nodeKeys[kind] else {
            throw SceneDecodeError(reason: .unknownKind, path: "\(path).kind")
        }
        try checkKeys(fields, allowed: allowed, path: path)

        let id = try stringField(fields, key: "id", path: path, required: true) ?? ""
        let depth = try numberField(fields, key: "depth", path: path, required: false) ?? 0
        let anim: [SceneAnimationTrack]
        if let animValue = fields["anim"] {
            let tracks = try array(animValue, path: "\(path).anim")
            var decoded: [SceneAnimationTrack] = []
            for (index, trackValue) in tracks.enumerated() {
                decoded.append(try decodeAnimationTrack(trackValue, path: "\(path).anim[\(index)]"))
            }
            anim = decoded
        } else {
            anim = []
        }

        switch kind {
        case .rect:
            return SceneNode(
                id: id, kind: kind, depth: depth, anim: anim,
                x: try numberField(fields, key: "x", path: path, required: true),
                y: try numberField(fields, key: "y", path: path, required: true),
                w: try numberField(fields, key: "w", path: path, required: true),
                h: try numberField(fields, key: "h", path: path, required: true),
                radius: try numberField(fields, key: "radius", path: path, required: false),
                strokeW: try numberField(fields, key: "strokeW", path: path, required: false),
                fill: try colorField(fields, key: "fill", path: path, required: true),
                stroke: try colorField(fields, key: "stroke", path: path, required: false)
            )
        case .gradient:
            return SceneNode(
                id: id, kind: kind, depth: depth, anim: anim,
                x: try numberField(fields, key: "x", path: path, required: true),
                y: try numberField(fields, key: "y", path: path, required: true),
                w: try numberField(fields, key: "w", path: path, required: true),
                h: try numberField(fields, key: "h", path: path, required: true),
                top: try colorField(fields, key: "top", path: path, required: true),
                bottom: try colorField(fields, key: "bottom", path: path, required: true)
            )
        case .ellipse:
            return SceneNode(
                id: id, kind: kind, depth: depth, anim: anim,
                cx: try numberField(fields, key: "cx", path: path, required: true),
                cy: try numberField(fields, key: "cy", path: path, required: true),
                rx: try numberField(fields, key: "rx", path: path, required: true),
                ry: try numberField(fields, key: "ry", path: path, required: true),
                strokeW: try numberField(fields, key: "strokeW", path: path, required: false),
                fill: try colorField(fields, key: "fill", path: path, required: false),
                stroke: try colorField(fields, key: "stroke", path: path, required: false)
            )
        case .poly:
            var points: [ScenePoint] = []
            if let ptsValue = fields["pts"] {
                let rawPoints = try array(ptsValue, path: "\(path).pts")
                for (index, pointValue) in rawPoints.enumerated() {
                    points.append(try decodePoint(pointValue, path: "\(path).pts[\(index)]"))
                }
            } else {
                throw SceneDecodeError(reason: .badNumber, path: "\(path).pts", detail: "missing points")
            }
            return SceneNode(
                id: id, kind: kind, depth: depth, anim: anim,
                strokeW: try numberField(fields, key: "strokeW", path: path, required: false),
                pts: points,
                fill: try colorField(fields, key: "fill", path: path, required: false),
                stroke: try colorField(fields, key: "stroke", path: path, required: false)
            )
        case .path:
            var commands: [ScenePathCommand] = []
            if let dValue = fields["d"] {
                let rawCommands = try array(dValue, path: "\(path).d")
                for (index, commandValue) in rawCommands.enumerated() {
                    commands.append(try decodePathCommand(commandValue, path: "\(path).d[\(index)]"))
                }
            } else {
                throw SceneDecodeError(reason: .badNumber, path: "\(path).d", detail: "missing path commands")
            }
            return SceneNode(
                id: id, kind: kind, depth: depth, anim: anim,
                strokeW: try numberField(fields, key: "strokeW", path: path, required: false),
                d: commands,
                fill: try colorField(fields, key: "fill", path: path, required: false),
                stroke: try colorField(fields, key: "stroke", path: path, required: false)
            )
        case .text:
            guard let slotValue = fields["slot"] else {
                throw SceneDecodeError(reason: .textSource, path: "\(path).slot")
            }
            let slot = try decodeSlot(slotValue, path: "\(path).slot")
            let align: SceneTextAlign? = fields["align"] == nil
                ? .center : try enumField(fields, key: "align", path: path, reason: .unknownKind)
            let weight: SceneTextWeight = fields["weight"] == nil
                ? .regular : try enumField(fields, key: "weight", path: path, reason: .unknownKind)
            return SceneNode(
                id: id, kind: kind, depth: depth, anim: anim,
                x: try numberField(fields, key: "x", path: path, required: true),
                y: try numberField(fields, key: "y", path: path, required: true),
                slot: slot,
                size: try numberField(fields, key: "size", path: path, required: true),
                color: try colorField(fields, key: "color", path: path, required: true),
                align: align,
                weight: weight
            )
        case .pixelGrid:
            var rows: [String] = []
            if let rowsValue = fields["rows"] {
                let rawRows = try array(rowsValue, path: "\(path).rows")
                for (index, rowValue) in rawRows.enumerated() {
                    guard case let .string(row) = rowValue else {
                        throw SceneDecodeError(reason: .unknownKey, path: "\(path).rows[\(index)]")
                    }
                    rows.append(row)
                }
            } else {
                throw SceneDecodeError(reason: .unknownKey, path: "\(path).rows", detail: "missing rows")
            }
            var colors: [String: String] = [:]
            if let colorsValue = fields["colors"] {
                let colorObject = try object(colorsValue, path: "\(path).colors")
                for key in colorObject.keys.sorted() {
                    let value = colorObject[key] ?? .null
                    guard case let .string(color) = value, isColorValue(color) else {
                        throw SceneDecodeError(reason: .badColor, path: "\(path).colors.\(key)")
                    }
                    colors[key] = color
                }
            } else {
                throw SceneDecodeError(reason: .unknownKey, path: "\(path).colors", detail: "missing colors")
            }
            return SceneNode(
                id: id, kind: kind, depth: depth, anim: anim,
                x: try numberField(fields, key: "x", path: path, required: true),
                y: try numberField(fields, key: "y", path: path, required: true),
                w: try numberField(fields, key: "w", path: path, required: true),
                rows: rows, colors: colors
            )
        case .particles:
            let preset: SceneParticlePreset? = fields["preset"] == nil
                ? nil : try enumField(fields, key: "preset", path: path, reason: .unknownKind)
            guard case let .integer(seed)? = fields["seed"] else {
                throw SceneDecodeError(reason: .badNumber, path: "\(path).seed", detail: "expected an exact integer seed")
            }
            return SceneNode(
                id: id, kind: kind, depth: depth, anim: anim,
                x: try numberField(fields, key: "x", path: path, required: true),
                y: try numberField(fields, key: "y", path: path, required: true),
                w: try numberField(fields, key: "w", path: path, required: true),
                h: try numberField(fields, key: "h", path: path, required: true),
                size: try numberField(fields, key: "size", path: path, required: true),
                color: try colorField(fields, key: "color", path: path, required: true),
                preset: preset, seed: seed,
                count: try integerField(fields, key: "count", path: path, required: true)
            )
        case .image:
            let fit: SceneImageFit = fields["fit"] == nil
                ? .cover : try enumField(fields, key: "fit", path: path, reason: .unknownKind)
            return SceneNode(
                id: id, kind: kind, depth: depth, anim: anim,
                x: try numberField(fields, key: "x", path: path, required: true),
                y: try numberField(fields, key: "y", path: path, required: true),
                w: try numberField(fields, key: "w", path: path, required: true),
                h: try numberField(fields, key: "h", path: path, required: true),
                assetDigest: try stringField(fields, key: "assetDigest", path: path, required: true),
                fit: fit
            )
        case .character:
            return SceneNode(
                id: id, kind: kind, depth: depth, anim: anim,
                x: try numberField(fields, key: "x", path: path, required: true),
                y: try numberField(fields, key: "y", path: path, required: true),
                size: try numberField(fields, key: "size", path: path, required: true),
                ref: try stringField(fields, key: "ref", path: path, required: true),
                pose: try stringField(fields, key: "pose", path: path, required: true),
                expression: try stringField(fields, key: "expression", path: path, required: true)
            )
        }
    }

    static func decodeAnimationTrack(_ value: SceneJSONValue, path: String) throws -> SceneAnimationTrack {
        let fields = try object(value, path: path)
        try checkKeys(fields, allowed: ["prop", "keys", "ease"], path: path)
        let prop = try stringField(fields, key: "prop", path: path, required: true) ?? ""
        let ease: SceneEase = fields["ease"] == nil
            ? .linear : try enumField(fields, key: "ease", path: path, reason: .unknownKind)
        guard let keysValue = fields["keys"] else {
            throw SceneDecodeError(reason: .badNumber, path: "\(path).keys", detail: "missing keys")
        }
        let rawKeys = try array(keysValue, path: "\(path).keys")
        var keys: [SceneAnimationKey] = []
        for (index, keyValue) in rawKeys.enumerated() {
            let keyPath = "\(path).keys[\(index)]"
            let pair = try array(keyValue, path: keyPath)
            guard pair.count == 2 else {
                throw SceneDecodeError(reason: .badNumber, path: keyPath, detail: "key must be [t, value]")
            }
            let t = try numberValue(pair[0], path: "\(keyPath)[0]")
            let animationValue: SceneAnimationValue
            switch pair[1] {
            case let .integer(number):
                animationValue = .number(Double(number))
            case let .number(number):
                guard number.isFinite else {
                    throw SceneDecodeError(reason: .badNumber, path: "\(keyPath)[1]")
                }
                animationValue = .number(number)
            case let .string(string):
                guard isColorValue(string) else {
                    throw SceneDecodeError(reason: .badColor, path: "\(keyPath)[1]")
                }
                animationValue = .color(string)
            default:
                throw SceneDecodeError(reason: .badNumber, path: "\(keyPath)[1]")
            }
            keys.append(SceneAnimationKey(t: t, value: animationValue))
        }
        return SceneAnimationTrack(prop: prop, keys: keys, ease: ease)
    }

    static func decodeCamera(_ value: SceneJSONValue, path: String) throws -> SceneCameraKeyframe {
        let fields = try object(value, path: path)
        try checkKeys(fields, allowed: ["t", "scale", "x", "y", "ease"], path: path)
        let t = try numberField(fields, key: "t", path: path, required: true) ?? 0
        let scale = try numberField(fields, key: "scale", path: path, required: false) ?? 1
        let x = try numberField(fields, key: "x", path: path, required: false) ?? 0
        let y = try numberField(fields, key: "y", path: path, required: false) ?? 0
        let ease: SceneEase = fields["ease"] == nil
            ? .linear : try enumField(fields, key: "ease", path: path, reason: .unknownKind)
        return SceneCameraKeyframe(t: t, scale: scale, x: x, y: y, ease: ease)
    }

    static func decodeEffect(_ value: SceneJSONValue, path: String) throws -> SceneEffect {
        let fields = try object(value, path: path)
        guard let kindValue = fields["kind"], case let .string(kindString) = kindValue,
              let kind = SceneEffect.Kind(rawValue: kindString) else {
            throw SceneDecodeError(reason: .unknownKind, path: "\(path).kind")
        }
        switch kind {
        case .posterize:
            try checkKeys(fields, allowed: ["kind", "levels"], path: path)
            let levels = try integerField(fields, key: "levels", path: path, required: true)
            return SceneEffect(kind: kind, levels: levels)
        default:
            try checkKeys(fields, allowed: ["kind", "amount"], path: path)
            let amount = try numberField(fields, key: "amount", path: path, required: true)
            return SceneEffect(kind: kind, amount: amount)
        }
    }

    static func decodeSlot(_ value: SceneJSONValue, path: String) throws -> SceneTextSlot {
        guard let fields = try? object(value, path: path) else {
            throw SceneDecodeError(reason: .textSource, path: path)
        }
        guard let slotValue = fields["slot"], case let .string(slot) = slotValue else {
            throw SceneDecodeError(reason: .textSource, path: path)
        }
        switch slot {
        case "productName":
            try checkKeys(fields, allowed: ["slot"], path: path)
            return .productName
        case "line":
            try checkKeys(fields, allowed: ["slot", "id"], path: path)
            guard let idValue = fields["id"], case let .string(id) = idValue else {
                throw SceneDecodeError(reason: .badReference, path: "\(path).id")
            }
            return .line(id)
        case "fact":
            try checkKeys(fields, allowed: ["slot", "id"], path: path)
            guard let idValue = fields["id"], case let .string(id) = idValue else {
                throw SceneDecodeError(reason: .badReference, path: "\(path).id")
            }
            return .fact(id)
        case "label":
            try checkKeys(fields, allowed: ["slot", "name"], path: path)
            guard let nameValue = fields["name"], case let .string(name) = nameValue else {
                throw SceneDecodeError(reason: .badReference, path: "\(path).name")
            }
            return .label(name)
        default:
            throw SceneDecodeError(reason: .textSource, path: path)
        }
    }

    static func decodePoint(_ value: SceneJSONValue, path: String) throws -> ScenePoint {
        let pair = try array(value, path: path)
        guard pair.count == 2 else {
            throw SceneDecodeError(reason: .badNumber, path: path, detail: "point must be [x, y]")
        }
        let x = try numberValue(pair[0], path: "\(path)[0]")
        let y = try numberValue(pair[1], path: "\(path)[1]")
        return ScenePoint(x: x, y: y)
    }

    static func decodePathCommand(_ value: SceneJSONValue, path: String) throws -> ScenePathCommand {
        let command = try array(value, path: path)
        guard let first = command.first, case let .string(op) = first else {
            throw SceneDecodeError(reason: .unknownKind, path: path)
        }
        func point(at offset: Int) throws -> ScenePoint {
            let x = try numberValue(command[offset], path: "\(path)[\(offset)]")
            let y = try numberValue(command[offset + 1], path: "\(path)[\(offset + 1)]")
            return ScenePoint(x: x, y: y)
        }
        switch op {
        case "M":
            guard command.count == 3 else { throw SceneDecodeError(reason: .badNumber, path: path) }
            return .move(try point(at: 1))
        case "L":
            guard command.count == 3 else { throw SceneDecodeError(reason: .badNumber, path: path) }
            return .line(try point(at: 1))
        case "Q":
            guard command.count == 5 else { throw SceneDecodeError(reason: .badNumber, path: path) }
            return .quad(try point(at: 1), try point(at: 3))
        case "C":
            guard command.count == 7 else { throw SceneDecodeError(reason: .badNumber, path: path) }
            return .curve(try point(at: 1), try point(at: 3), try point(at: 5))
        case "Z":
            guard command.count == 1 else { throw SceneDecodeError(reason: .badNumber, path: path) }
            return .close
        default:
            throw SceneDecodeError(reason: .unknownKind, path: path)
        }
    }

    // MARK: Field helpers

    static func object(_ value: SceneJSONValue, path: String) throws -> [String: SceneJSONValue] {
        guard case let .object(fields) = value else {
            throw SceneDecodeError(reason: .unknownKey, path: path, detail: "expected object")
        }
        return fields
    }

    static func array(_ value: SceneJSONValue, path: String) throws -> [SceneJSONValue] {
        guard case let .array(items) = value else {
            throw SceneDecodeError(reason: .unknownKey, path: path, detail: "expected array")
        }
        return items
    }

    static func checkKeys(_ fields: [String: SceneJSONValue], allowed: Set<String>, path: String) throws {
        for key in fields.keys.sorted() where !allowed.contains(key) {
            let childPath = path.isEmpty ? key : "\(path).\(key)"
            throw SceneDecodeError(reason: .unknownKey, path: childPath)
        }
    }

    static func enumField<E: RawRepresentable>(_ fields: [String: SceneJSONValue], key: String, path: String,
                                                reason: SceneRefusalReason) throws -> E
    where E.RawValue == String {
        let childPath = path.isEmpty ? key : "\(path).\(key)"
        guard let value = fields[key], case let .string(raw) = value, let result = E(rawValue: raw) else {
            throw SceneDecodeError(reason: reason, path: childPath)
        }
        return result
    }

    static func stringField(_ fields: [String: SceneJSONValue], key: String, path: String,
                            required: Bool) throws -> String? {
        let childPath = "\(path).\(key)"
        guard let value = fields[key] else {
            if required { throw SceneDecodeError(reason: .unknownKey, path: childPath, detail: "missing string") }
            return nil
        }
        guard case let .string(string) = value else {
            throw SceneDecodeError(reason: .unknownKey, path: childPath, detail: "expected string")
        }
        return string
    }

    static func numberValue(_ value: SceneJSONValue, path: String) throws -> Double {
        switch value {
        case let .integer(number): return Double(number)
        case let .number(number) where number.isFinite: return number
        default: throw SceneDecodeError(reason: .badNumber, path: path)
        }
    }

    static func numberField(_ fields: [String: SceneJSONValue], key: String, path: String,
                            required: Bool) throws -> Double? {
        let childPath = "\(path).\(key)"
        guard let value = fields[key] else {
            if required { throw SceneDecodeError(reason: .badNumber, path: childPath, detail: "missing number") }
            return nil
        }
        return try numberValue(value, path: childPath)
    }

    static func integerValue(_ value: SceneJSONValue, path: String) throws -> Int {
        if case let .integer(number) = value { return number }
        let number = try numberValue(value, path: path)
        guard let integer = Int(exactly: number) else {
            throw SceneDecodeError(reason: .badNumber, path: path, detail: "expected integer")
        }
        return integer
    }

    static func integerField(_ fields: [String: SceneJSONValue], key: String, path: String,
                             required: Bool) throws -> Int? {
        let childPath = "\(path).\(key)"
        guard let value = fields[key] else {
            if required { throw SceneDecodeError(reason: .badNumber, path: childPath, detail: "missing integer") }
            return nil
        }
        return try integerValue(value, path: childPath)
    }

    static func colorField(_ fields: [String: SceneJSONValue], key: String, path: String,
                           required: Bool) throws -> String? {
        let childPath = "\(path).\(key)"
        guard let value = fields[key] else {
            if required { throw SceneDecodeError(reason: .badColor, path: childPath, detail: "missing color") }
            return nil
        }
        guard case let .string(color) = value, isColorValue(color) else {
            throw SceneDecodeError(reason: .badColor, path: childPath)
        }
        return color
    }

    static func isHexColor(_ color: String) -> Bool {
        let bytes = Array(color.utf8)
        guard bytes.first == 0x23, bytes.count == 7 || bytes.count == 9 else { return false }
        return bytes.dropFirst().allSatisfy(isHexDigit)
    }

    static func isColorValue(_ color: String) -> Bool {
        if isHexColor(color) { return true }
        let bytes = Array(color.utf8)
        guard bytes.first == 0x70, bytes.count >= 2 else { return false }
        return bytes.dropFirst().allSatisfy { (0x30...0x39).contains($0) }
    }

    static func isHexDigit(_ byte: UInt8) -> Bool {
        (0x30...0x39).contains(byte) || (0x41...0x46).contains(byte) || (0x61...0x66).contains(byte)
    }
}
