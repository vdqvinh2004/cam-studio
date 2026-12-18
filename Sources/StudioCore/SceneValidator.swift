import Foundation

/// Validation mode: draft accepts admitted assets; export additionally requires cleared rights.
public enum SceneValidationMode: String, Codable, Sendable {
    case draft, export
}

/// Pass, or an ordered list of closed refusal issues with only reason, path and optional limit.
public struct ValidationReport: Codable, Equatable, Sendable {
    public typealias Reason = SceneRefusalReason

    public struct Issue: Codable, Equatable, Sendable {
        public let reason: Reason
        public let path: String
        public let limit: Int?

        public init(reason: Reason, path: String, limit: Int? = nil) {
            self.reason = reason
            self.path = path
            self.limit = limit
        }
    }

    public let issues: [Issue]

    public init(issues: [Issue] = []) {
        self.issues = issues
    }

    public var isPass: Bool { issues.isEmpty }
}

/// Resolved references the validator may use: episode slots, approved characters, admitted assets,
/// and the style-release record hook.
public struct SceneValidationContext: Equatable, Sendable, Codable {
    public struct CharacterChoices: Codable, Equatable, Sendable {
        public let poses: [String]
        public let expressions: [String]

        public init(poses: [String], expressions: [String]) {
            self.poses = poses
            self.expressions = expressions
        }
    }

    public struct AssetInfo: Codable, Equatable, Sendable {
        public let kind: String
        public let exportUse: String

        public init(kind: String, exportUse: String) {
            self.kind = kind
            self.exportUse = exportUse
        }
    }

    public let lines: [String]
    public let facts: [String]
    public let characters: [String: CharacterChoices]
    public let assets: [String: AssetInfo]
    public let releasedStyles: Set<SceneStyle>?
    public let productName: String?
    public let lineTexts: [String: LocalizedText]?
    public let factTexts: [String: LocalizedText]?

    public init(lines: [String] = [], facts: [String] = [],
                characters: [String: CharacterChoices] = [:],
                assets: [String: AssetInfo] = [:],
                releasedStyles: Set<SceneStyle>? = nil,
                productName: String? = nil,
                lineTexts: [String: LocalizedText]? = nil,
                factTexts: [String: LocalizedText]? = nil) {
        self.lines = lines
        self.facts = facts
        self.characters = characters
        self.assets = assets
        self.releasedStyles = releasedStyles
        self.productName = productName
        self.lineTexts = lineTexts
        self.factTexts = factTexts
    }
}

public enum SceneValidator {
    public static func validate(_ data: Data, context: SceneValidationContext = .init(),
                                mode: SceneValidationMode = .draft) -> ValidationReport {
        do {
            let scene = try SceneV1.decode(data)
            return validate(scene, context: context, mode: mode)
        } catch let error as SceneDecodeError {
            return ValidationReport(issues: [.init(reason: error.reason, path: error.path, limit: nil)])
        } catch {
            return ValidationReport(issues: [.init(reason: .unknownKey, path: "", limit: nil)])
        }
    }

    public static func validate(_ scene: SceneV1, context: SceneValidationContext = .init(),
                                mode: SceneValidationMode = .draft) -> ValidationReport {
        var checker = Checker(scene: scene, context: context, mode: mode)
        return checker.run()
    }
}

private struct Checker {
    let scene: SceneV1
    let context: SceneValidationContext
    let mode: SceneValidationMode
    var issues: [ValidationReport.Issue] = []

    init(scene: SceneV1, context: SceneValidationContext, mode: SceneValidationMode) {
        self.scene = scene
        self.context = context
        self.mode = mode
    }

    mutating func add(_ reason: SceneRefusalReason, _ path: String, limit: Int? = nil) {
        issues.append(.init(reason: reason, path: path, limit: limit))
    }

    mutating func run() -> ValidationReport {
        if let released = context.releasedStyles, !released.contains(scene.style) {
            add(.styleNotReleased, "style")
        }
        if scene.version != SceneLimits.supportedVersion {
            add(.unsupportedVersion, "version")
        }
        if scene.palette.count > SceneLimits.maxPalette {
            add(.outOfRange, "palette", limit: SceneLimits.maxPalette)
        }
        for (index, color) in scene.palette.enumerated() where !isHexColor(color) {
            add(.badColor, "palette[\(index)]")
        }
        checkColor(scene.background.top, path: "background.top")
        checkColor(scene.background.bottom, path: "background.bottom")

        if scene.nodes.isEmpty {
            add(.outOfRange, "nodes", limit: SceneLimits.maxNodes)
        }
        if scene.nodes.count > SceneLimits.maxNodes {
            add(.tooManyNodes, "nodes", limit: SceneLimits.maxNodes)
        }
        if scene.effects.count > SceneLimits.maxEffects {
            add(.tooManyEffects, "effects", limit: SceneLimits.maxEffects)
        }
        if scene.canonicalBytes.count > SceneLimits.maxCanonicalBytes {
            add(.sceneTooLarge, "nodes", limit: SceneLimits.maxCanonicalBytes)
        }

        let totalPoints = scene.nodes.reduce(0) { $0 + pointCount($1) }
        if totalPoints > SceneLimits.maxPointsPerScene {
            add(.tooManyPoints, "nodes", limit: SceneLimits.maxPointsPerScene)
        }
        let totalCells = scene.nodes.reduce(0) { $0 + gridCellCount($1) }
        if totalCells > SceneLimits.maxGridCellsPerScene {
            add(.gridTooLarge, "nodes", limit: SceneLimits.maxGridCellsPerScene)
        }

        validateLowres()
        validateCamera()
        validateEffects()

        var seenIDs: Set<String> = []
        var particleTotal = 0
        for (index, node) in scene.nodes.enumerated() {
            let path = "nodes[\(index)]"
            if !seenIDs.insert(node.id).inserted {
                add(.duplicateID, "\(path).id")
            }
            validateNodeID(node.id, path: "\(path).id")
            validateNode(node, path: path, particleTotal: &particleTotal)
        }
        return ValidationReport(issues: issues)
    }

    mutating func validateLowres() {
        if let lowres = scene.lowres {
            guard lowres.count == 2, SceneLimits.allowedLowres.contains(lowres) else {
                add(.outOfRange, "lowres")
                return
            }
        } else if scene.style == .pixel {
            add(.outOfRange, "lowres")
        }
    }

    mutating func validateCamera() {
        if scene.camera.count > SceneLimits.maxCameraKeyframes {
            add(.badKeyframe, "camera", limit: SceneLimits.maxCameraKeyframes)
        }
        var previous: Double = -1
        for (index, keyframe) in scene.camera.enumerated() {
            let path = "camera[\(index)]"
            if !keyframe.t.isFinite || keyframe.t < 0 || keyframe.t > 1 || keyframe.t <= previous {
                add(.badKeyframe, path)
            }
            if !keyframe.scale.isFinite || keyframe.scale < SceneLimits.minCameraScale
                || keyframe.scale > SceneLimits.maxCameraScale {
                add(.badKeyframe, path)
            }
            if !keyframe.x.isFinite || !(-1...1).contains(keyframe.x)
                || !keyframe.y.isFinite || !(-1...1).contains(keyframe.y) {
                add(.badKeyframe, path)
            }
            previous = keyframe.t
        }
    }

    mutating func validateEffects() {
        for (index, effect) in scene.effects.enumerated() {
            let path = "effects[\(index)]"
            switch effect.kind {
            case .posterize:
                guard let levels = effect.levels,
                      (SceneLimits.minPosterizeLevels...SceneLimits.maxPosterizeLevels).contains(levels) else {
                    add(.outOfRange, "\(path).levels")
                    continue
                }
            default:
                guard let amount = effect.amount, amount.isFinite,
                      amount >= 0, amount <= SceneLimits.maxEffectAmount else {
                    add(.outOfRange, "\(path).amount")
                    continue
                }
            }
        }
    }

    mutating func validateNodeID(_ id: String, path: String) {
        let bytes = Array(id.utf8)
        let validBytes = bytes.allSatisfy {
            (0x61...0x7A).contains($0) || (0x30...0x39).contains($0) || $0 == 0x2D || $0 == 0x5F
        }
        if bytes.isEmpty || bytes.count > 32 || !validBytes {
            add(.outOfRange, path)
        }
    }

    mutating func validateNode(_ node: SceneNode, path: String, particleTotal: inout Int) {
        if !node.depth.isFinite || node.depth < SceneLimits.minDepth || node.depth > SceneLimits.maxDepth {
            add(.outOfRange, "\(path).depth")
        }
        validateAnimation(node, path: path)

        switch node.kind {
        case .rect:
            checkCoordinate(node.x, path: "\(path).x")
            checkCoordinate(node.y, path: "\(path).y")
            checkSize(node.w, path: "\(path).w")
            checkSize(node.h, path: "\(path).h")
            checkNonNegative(node.radius, path: "\(path).radius")
            checkStrokeWidth(node.strokeW, path: "\(path).strokeW")
            checkColor(node.fill, path: "\(path).fill")
            checkColor(node.stroke, path: "\(path).stroke")
        case .gradient:
            checkCoordinate(node.x, path: "\(path).x")
            checkCoordinate(node.y, path: "\(path).y")
            checkSize(node.w, path: "\(path).w")
            checkSize(node.h, path: "\(path).h")
            checkColor(node.top, path: "\(path).top")
            checkColor(node.bottom, path: "\(path).bottom")
        case .ellipse:
            checkCoordinate(node.cx, path: "\(path).cx")
            checkCoordinate(node.cy, path: "\(path).cy")
            checkSize(node.rx, path: "\(path).rx")
            checkSize(node.ry, path: "\(path).ry")
            checkStrokeWidth(node.strokeW, path: "\(path).strokeW")
            checkColor(node.fill, path: "\(path).fill")
            checkColor(node.stroke, path: "\(path).stroke")
        case .poly:
            validatePoly(node, path: path)
            checkStrokeWidth(node.strokeW, path: "\(path).strokeW")
            checkColor(node.fill, path: "\(path).fill")
            checkColor(node.stroke, path: "\(path).stroke")
        case .path:
            validatePath(node, path: path)
            checkStrokeWidth(node.strokeW, path: "\(path).strokeW")
            checkColor(node.fill, path: "\(path).fill")
            checkColor(node.stroke, path: "\(path).stroke")
        case .text:
            validateText(node, path: path)
        case .pixelGrid:
            validatePixelGrid(node, path: path)
        case .particles:
            validateParticles(node, path: path, particleTotal: &particleTotal)
        case .image:
            validateImage(node, path: path)
        case .character:
            validateCharacter(node, path: path)
        }
    }

    mutating func validateAnimation(_ node: SceneNode, path: String) {
        if node.anim.count > SceneLimits.maxAnimTracks {
            add(.badKeyframe, "\(path).anim", limit: SceneLimits.maxAnimTracks)
        }
        let allowedProps = Self.animatableProps(for: node.kind)
        for (trackIndex, track) in node.anim.enumerated() {
            let trackPath = "\(path).anim[\(trackIndex)]"
            let propAllowed = allowedProps.contains(track.prop)
            if !propAllowed {
                add(.badKeyframe, "\(trackPath).prop")
            }
            if track.keys.count < SceneLimits.minAnimKeys || track.keys.count > SceneLimits.maxAnimKeys {
                add(.badKeyframe, "\(trackPath).keys", limit: SceneLimits.maxAnimKeys)
            }
            var previous: Double = -1
            for (keyIndex, key) in track.keys.enumerated() {
                let keyPath = "\(trackPath).keys[\(keyIndex)]"
                if !key.t.isFinite || key.t < 0 || key.t > 1 || key.t <= previous {
                    add(.badKeyframe, "\(keyPath).t")
                }
                previous = key.t
                if propAllowed {
                    validateAnimationValue(node: node, prop: track.prop, value: key.value, path: keyPath)
                } else {
                    switch key.value {
                    case let .number(value):
                        if !value.isFinite { add(.badNumber, keyPath) }
                    case let .color(color):
                        checkColor(color, path: keyPath)
                    }
                }
            }
        }
    }

    static func animatableProps(for kind: SceneNode.Kind) -> Set<String> {
        let common: Set<String> = ["opacity", "rotation", "scale"]
        switch kind {
        case .rect: return common.union(["size", "x", "y", "w", "h", "fill"])
        case .gradient: return common.union(["size", "x", "y", "w", "h"])
        case .ellipse: return common.union(["size", "cx", "cy", "rx", "ry", "fill"])
        case .poly: return common.union(["fill"])
        case .path: return common.union(["fill"])
        case .text: return common.union(["size", "x", "y"])
        case .pixelGrid: return common.union(["size", "x", "y", "w"])
        case .particles: return common.union(["size", "x", "y", "w", "h"])
        case .image: return common.union(["size", "x", "y", "w", "h"])
        case .character: return common.union(["size", "x", "y"])
        }
    }

    mutating func validateAnimationValue(node: SceneNode, prop: String, value: SceneAnimationValue, path: String) {
        if prop == "fill" {
            guard case let .color(color) = value else {
                add(.badKeyframe, path)
                return
            }
            checkColor(color, path: path)
            return
        }
        guard case let .number(number) = value else {
            add(.badKeyframe, path)
            return
        }
        guard number.isFinite else {
            add(.badNumber, path)
            return
        }
        switch prop {
        case "opacity":
            if number < 0 || number > 1 { add(.outOfRange, path) }
        case "x", "y", "cx", "cy":
            if number < SceneLimits.minCoordinate || number > SceneLimits.maxCoordinate {
                add(.outOfRange, path)
            }
        case "size":
            switch node.kind {
            case .text:
                if number < SceneLimits.minTextSize || number > SceneLimits.maxTextSize {
                    add(.outOfRange, path)
                }
            case .particles:
                if number <= 0 || number > SceneLimits.maxParticleSize { add(.outOfRange, path) }
            default:
                if number <= 0 || number > SceneLimits.maxSize { add(.outOfRange, path) }
            }
        case "w", "h", "rx", "ry", "scale":
            if number <= 0 || number > SceneLimits.maxSize { add(.outOfRange, path) }
        case "rotation":
            break
        default:
            add(.badKeyframe, path)
        }
    }

    mutating func validatePoly(_ node: SceneNode, path: String) {
        guard let points = node.pts else {
            add(.outOfRange, "\(path).pts")
            return
        }
        if !(SceneLimits.minPolyPoints...SceneLimits.maxPolyPoints).contains(points.count) {
            add(.outOfRange, "\(path).pts", limit: SceneLimits.maxPolyPoints)
        }
        for (index, point) in points.enumerated() {
            checkCoordinate(point.x, path: "\(path).pts[\(index)]")
            checkCoordinate(point.y, path: "\(path).pts[\(index)]")
        }
    }

    mutating func validatePath(_ node: SceneNode, path: String) {
        guard let commands = node.d else {
            add(.outOfRange, "\(path).d")
            return
        }
        if commands.count > SceneLimits.maxPathCommands {
            add(.pathTooLong, "\(path).d", limit: SceneLimits.maxPathCommands)
            return
        }
        guard let first = commands.first, case .move = first else {
            add(.outOfRange, "\(path).d")
            return
        }
        for (index, command) in commands.enumerated() {
            let commandPath = "\(path).d[\(index)]"
            switch command {
            case let .move(point), let .line(point):
                checkCoordinate(point.x, path: commandPath)
                checkCoordinate(point.y, path: commandPath)
            case let .quad(c1, point):
                checkCoordinate(c1.x, path: commandPath)
                checkCoordinate(c1.y, path: commandPath)
                checkCoordinate(point.x, path: commandPath)
                checkCoordinate(point.y, path: commandPath)
            case let .curve(c1, c2, point):
                checkCoordinate(c1.x, path: commandPath)
                checkCoordinate(c1.y, path: commandPath)
                checkCoordinate(c2.x, path: commandPath)
                checkCoordinate(c2.y, path: commandPath)
                checkCoordinate(point.x, path: commandPath)
                checkCoordinate(point.y, path: commandPath)
            case .close:
                break
            }
        }
    }

    mutating func validateText(_ node: SceneNode, path: String) {
        if let slot = node.slot {
            validateSlot(slot, path: "\(path).slot")
        } else {
            add(.textSource, "\(path).slot")
        }
        checkCoordinate(node.x, path: "\(path).x")
        checkCoordinate(node.y, path: "\(path).y")
        if let size = node.size {
            if !size.isFinite {
                add(.badNumber, "\(path).size")
            } else if size < SceneLimits.minTextSize || size > SceneLimits.maxTextSize {
                add(.outOfRange, "\(path).size")
            }
        }
        checkColor(node.color, path: "\(path).color")
    }

    mutating func validateSlot(_ slot: SceneTextSlot, path: String) {
        switch slot {
        case .productName:
            checkTextLength(context.productName, path: path)
        case let .line(id):
            guard context.lines.contains(id) else {
                add(.badReference, "\(path).id")
                return
            }
            if let text = context.lineTexts?[id] {
                checkLocalizedLength(text, path: path)
            }
        case let .fact(id):
            guard context.facts.contains(id) else {
                add(.badReference, "\(path).id")
                return
            }
            if let text = context.factTexts?[id] {
                checkLocalizedLength(text, path: path)
            }
        case let .label(name):
            guard let text = SceneLabels.text(for: name) else {
                add(.badReference, "\(path).name")
                return
            }
            if text.en.count > SceneLimits.maxTextCharacters || text.vi.count > SceneLimits.maxTextCharacters {
                add(.textTooLong, path, limit: SceneLimits.maxTextCharacters)
            }
        }
    }

    mutating func checkTextLength(_ text: String?, path: String) {
        guard let text else { return }
        if text.count > SceneLimits.maxTextCharacters {
            add(.textTooLong, path, limit: SceneLimits.maxTextCharacters)
        }
    }

    mutating func checkLocalizedLength(_ text: LocalizedText, path: String) {
        if text.en.count > SceneLimits.maxTextCharacters || text.vi.count > SceneLimits.maxTextCharacters {
            add(.textTooLong, path, limit: SceneLimits.maxTextCharacters)
        }
    }

    mutating func validatePixelGrid(_ node: SceneNode, path: String) {
        checkCoordinate(node.x, path: "\(path).x")
        checkCoordinate(node.y, path: "\(path).y")
        checkSize(node.w, path: "\(path).w")
        guard let rows = node.rows, !rows.isEmpty else {
            add(.gridTooLarge, "\(path).rows")
            return
        }
        if rows.count > SceneLimits.maxGridSide {
            add(.gridTooLarge, "\(path).rows", limit: SceneLimits.maxGridSide)
            return
        }
        let columns = rows[0].count
        if columns == 0 || columns > SceneLimits.maxGridSide || rows.contains(where: { $0.count != columns }) {
            add(.gridTooLarge, "\(path).rows", limit: SceneLimits.maxGridSide)
        }
        if let colors = node.colors {
            for key in colors.keys.sorted() {
                checkColor(colors[key], path: "\(path).colors.\(key)")
            }
        }
    }

    mutating func validateParticles(_ node: SceneNode, path: String, particleTotal: inout Int) {
        checkCoordinate(node.x, path: "\(path).x")
        checkCoordinate(node.y, path: "\(path).y")
        checkSize(node.w, path: "\(path).w")
        checkSize(node.h, path: "\(path).h")
        if let size = node.size {
            if !size.isFinite {
                add(.badNumber, "\(path).size")
            } else if size <= 0 || size > SceneLimits.maxParticleSize {
                add(.outOfRange, "\(path).size")
            }
        }
        if let count = node.count {
            if count < 0 {
                add(.outOfRange, "\(path).count")
            } else if count > SceneLimits.maxParticlesPerScene - particleTotal {
                add(.tooManyParticles, "\(path).count", limit: SceneLimits.maxParticlesPerScene)
            } else {
                particleTotal += count
            }
        }
        checkColor(node.color, path: "\(path).color")
    }

    mutating func validateImage(_ node: SceneNode, path: String) {
        checkCoordinate(node.x, path: "\(path).x")
        checkCoordinate(node.y, path: "\(path).y")
        checkSize(node.w, path: "\(path).w")
        checkSize(node.h, path: "\(path).h")
        guard let digest = node.assetDigest, let asset = context.assets[digest] else {
            add(.badReference, "\(path).assetDigest")
            return
        }
        if asset.kind != "photo" {
            add(.badReference, "\(path).assetDigest")
            return
        }
        if mode == .export && asset.exportUse != "cleared" {
            add(.badReference, "\(path).assetDigest")
        }
    }

    mutating func validateCharacter(_ node: SceneNode, path: String) {
        checkCoordinate(node.x, path: "\(path).x")
        checkCoordinate(node.y, path: "\(path).y")
        checkSize(node.size, path: "\(path).size")
        guard let ref = node.ref, let character = context.characters[ref] else {
            add(.badReference, "\(path).ref")
            return
        }
        guard let pose = node.pose, character.poses.contains(pose) else {
            add(.badReference, "\(path).pose")
            return
        }
        guard let expression = node.expression, character.expressions.contains(expression) else {
            add(.badReference, "\(path).expression")
            return
        }
    }

    mutating func checkCoordinate(_ value: Double?, path: String) {
        guard let value else { return }
        if !value.isFinite {
            add(.badNumber, path)
        } else if value < SceneLimits.minCoordinate || value > SceneLimits.maxCoordinate {
            add(.outOfRange, path)
        }
    }

    mutating func checkSize(_ value: Double?, path: String) {
        guard let value else { return }
        if !value.isFinite {
            add(.badNumber, path)
        } else if value <= 0 || value > SceneLimits.maxSize {
            add(.outOfRange, path)
        }
    }

    mutating func checkNonNegative(_ value: Double?, path: String) {
        guard let value else { return }
        if !value.isFinite {
            add(.badNumber, path)
        } else if value < 0 || value > SceneLimits.maxSize {
            add(.outOfRange, path)
        }
    }

    mutating func checkStrokeWidth(_ value: Double?, path: String) {
        guard let value else { return }
        if !value.isFinite {
            add(.badNumber, path)
        } else if value < SceneLimits.minStrokeWidth || value > SceneLimits.maxStrokeWidth {
            add(.outOfRange, path)
        }
    }

    mutating func checkColor(_ color: String?, path: String) {
        guard let color else { return }
        if isHexColor(color) { return }
        if let index = paletteIndex(color) {
            if index >= scene.palette.count {
                add(.badReference, path)
            }
            return
        }
        add(.badColor, path)
    }

    func pointCount(_ node: SceneNode) -> Int {
        switch node.kind {
        case .rect: return 4
        case .ellipse: return 16
        case .poly: return node.pts?.count ?? 0
        case .path:
            return (node.d ?? []).reduce(0) { total, command in
                switch command {
                case .move, .line: return total + 1
                case .quad: return total + 2
                case .curve: return total + 3
                case .close: return total
                }
            }
        default: return 0
        }
    }

    func gridCellCount(_ node: SceneNode) -> Int {
        guard node.kind == .pixelGrid, let rows = node.rows else { return 0 }
        return rows.reduce(0) { $0 + $1.count }
    }
}

private func isHexColor(_ color: String) -> Bool {
    let bytes = Array(color.utf8)
    guard bytes.first == 0x23, bytes.count == 7 || bytes.count == 9 else { return false }
    return bytes.dropFirst().allSatisfy(isHexDigit)
}

private func paletteIndex(_ color: String) -> Int? {
    let bytes = Array(color.utf8)
    guard bytes.first == 0x70, bytes.count >= 2,
          bytes.dropFirst().allSatisfy({ (0x30...0x39).contains($0) }) else { return nil }
    return Int(String(decoding: bytes.dropFirst(), as: UTF8.self))
}

private func isHexDigit(_ byte: UInt8) -> Bool {
    (0x30...0x39).contains(byte) || (0x41...0x46).contains(byte) || (0x61...0x66).contains(byte)
}
