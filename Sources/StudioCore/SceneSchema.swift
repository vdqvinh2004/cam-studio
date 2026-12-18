import Foundation

/// The structured-output schema and short prompt spec for `SceneV1` (T019).
///
/// Both provider CLIs receive the schema as-is: Claude through `--json-schema` and Codex through
/// `--output-schema`. The schema uses only keywords already exercised by the 001 planning and edit
/// schemas (`type`, `properties`, `required`, `additionalProperties`, `items`, `enum`, `anyOf`) and
/// describes the closed object shape only. Lengths, numeric ranges, caps, colour/text syntax and
/// reference resolution stay in `SceneValidator`, which is the authority.
///
/// shortcut: no `minItems`, `maxItems`, `minimum`, `maximum`, `pattern` or `$ref` until a live
/// Claude/Codex call proves the installed CLIs accept them; 001 found Claude rejected or ignored
/// `minItems`/`maxItems`, so schema acceptance is only a shape gate and local validation stays exact.
public enum SceneSchema {
    /// The closed top-level SceneV1 JSON schema shared by the Claude and Codex structured-output routes.
    public static var jsonSchema: [String: Any] { makeSchema() }

    /// The short scene spec text placed before the shot brief in every scene authoring request.
    public static let specText = """
    You write ONE SceneV1 JSON object for a vertical 1080x1920 video frame (9:16). Output only UTF-8 JSON: no prose, no code fence, duplicate keys, nulls, code, SVG, or unlisted keys. Use finite numbers. Ranges below are inclusive unless marked otherwise.
    Coordinates are fractions (not pixels or percentages): x of canvas width, y of canvas height, origin top-left. A square with w=s has h=s*0.5625. \(Rule.color).

    Top level: version=\(SceneLimits.supportedVersion), style (\(choices(SceneStyle.allCases)); use the requested style), palette (\(Rule.palette)), background{top,bottom}, nodes (\(Rule.nodes)), effects (\(Rule.effects); use [] for none), optional camera and lowres. lowres: \(Rule.lowres). Upscale pixel art with nearest-neighbour.

    Nodes draw in array order. Common fields: id (\(Rule.id)), kind, optional depth (\(Rule.depth)) and anim. x/y/cx/cy and poly/path coordinates: \(Rule.coordinate). w/h/rx/ry: \(Rule.size). Default to 0..1 for on-screen geometry. radius: \(Rule.radius); strokeW: \(Rule.stroke), both fractions of width.
    - rect: x,y,w,h,fill; optional radius,stroke,strokeW
    - gradient: x,y,w,h,top,bottom (vertical)
    - ellipse: cx,cy,rx,ry; optional fill,stroke,strokeW
    - poly: pts (\(Rule.poly)); optional fill,stroke,strokeW
    - path: d (\(Rule.path)); optional fill,stroke,strokeW
    - text: slot,x,y (baseline),size (\(Rule.textSize) of width),color; optional align (\(choices(SceneTextAlign.allCases))), weight (\(choices(SceneTextWeight.allCases))); no literal text
    - pixelGrid: x,y,w (total grid width, square cells),rows (\(Rule.grid)),colors{char:color}; unmapped chars are transparent
    - particles: seed (\(Rule.seed)),count (\(Rule.particles)),x,y,w,h (region),size (\(Rule.particleSize) of width),color; \(Rule.preset)
    - image: assetDigest,x,y,w,h; optional fit (\(choices(SceneImageFit.allCases))); only an approved photo digest, no URL or path
    - character: ref,pose,expression,x,y,size (\(Rule.size)); use approved character name and that character's approved pose/expression IDs, no trait overrides

    Text slot forms: \(Rule.slots). Use only supplied line/fact IDs. Label names: \(choices(SceneLabel.allCases)). \(Rule.textLength).

    Camera: [{t,scale,x,y,ease}], \(Rule.camera). Scale: \(Rule.cameraScale); x/y: \(Rule.cameraOffset).
    Node anim: [{prop,keys:[[t,value],...],ease}], \(Rule.tracks); keys: \(Rule.keys). Both camera and anim: \(Rule.time); ease: \(choices(SceneEase.allCases)).
    Allowed anim props for every kind: \(SceneNode.Kind.commonAnimationProperties.joined(separator: "|")). Additional props by kind: \(animationPropertiesText).
    Animated values: fill uses a color; all others use finite numbers. opacity: \(Rule.opacity); rotation: finite radians; x/y/cx/cy: \(Rule.coordinate); w/h/rx/ry/scale: \(Rule.size); size: same range as the kind's size (text \(Rule.textSize), particles \(Rule.particleSize), all other allowed kinds \(Rule.size)).

    Effect forms: {kind:\(choices(amountEffectKinds)),amount} (\(Rule.amount)) or {kind:posterize,levels} (\(Rule.levels)).
    Scene totals: \(Rule.points); \(Rule.cells); \(Rule.bytes). Do not exceed JSON depth \(SceneLimits.maxJSONDepth) or raw reply size \(maxReplyBytes / 1024) KiB.
    \(costGuidance)
    Keep important shapes in frame; keep text inside 6% margins with contrast at least 4.5:1. Use a coherent palette and clear silhouettes.
    """

    package static let maxReplyBytes = 128 * 1024
    static let amountEffectKinds = SceneEffect.Kind.allCases.filter { $0 != .posterize }

    static func choices<T: RawRepresentable>(_ values: [T]) -> String where T.RawValue == String {
        values.map(\.rawValue).joined(separator: "|")
    }

    private static var animationPropertiesText: String {
        SceneNode.Kind.allCases.map { kind in
            let extra = kind.animationProperties.dropFirst(SceneNode.Kind.commonAnimationProperties.count)
            return "\(kind.rawValue): \(extra.joined(separator: "|"))"
        }.joined(separator: "; ")
    }

    static let costLimits = "at most \(SceneCost.nodeBudgetMilliseconds) ms per node and \(SceneCost.frameBudgetMilliseconds) ms per frame after the \(SceneCost.frameSafetyFactor)x safety factor"
    static let costGuidance = """
    Render budget: \(costLimits). Before that factor, add \(SceneCost.baseMilliseconds) ms base, node costs and fixed effect costs (\(effectCosts)). Low effect amounts do not reduce cost. Each distinct photo adds \(SceneCost.imageDecodeMilliseconds) ms. Start with about 20 simple nodes, small covered areas, no effects or one cheap effect, short paths, and near-1x zoom. For particles, start with at most 100 tiny particles (size <=0.01); count, zoom and especially particle size increase cost. If including a photo, use one asset, skip effects and keep other details sparse. These are starting points, not guarantees or substitutes for the hard caps.
    """

    private static var effectCosts: String {
        SceneEffect.Kind.allCases.map { "\($0.rawValue) \(SceneCost.effectCost(.init(kind: $0))) ms" }
            .joined(separator: ", ")
    }

    enum Rule {
        static let id = "unique id, 1..\(SceneLimits.maxNodeIDBytes) ASCII characters: a-z, 0-9, _ or -"
        static let color = "colors are #RRGGBB, #RRGGBBAA or pN (zero-based index into palette)"
        static let palette = "0..\(SceneLimits.maxPalette) entries, hex colors only"
        static let lowres = {
            let pairs = SceneLimits.allowedLowres.map { "[\($0.map(String.init).joined(separator: ","))]" }
            return "one of \(pairs.joined(separator: ", ")); required for pixel"
        }()
        static let nodes = "\(SceneLimits.minNodes)..\(SceneLimits.maxNodes) nodes"
        static let effects = "0..\(SceneLimits.maxEffects) effects"
        static let depth = "\(SceneLimits.minDepth)..\(SceneLimits.maxDepth)"
        static let coordinate = "\(SceneLimits.minCoordinate)..\(SceneLimits.maxCoordinate)"
        static let size = "0 < value <= \(SceneLimits.maxSize)"
        static let radius = "0..\(SceneLimits.maxSize)"
        static let stroke = "\(SceneLimits.minStrokeWidth)..\(SceneLimits.maxStrokeWidth)"
        static let poly = "\(SceneLimits.minPolyPoints)..\(SceneLimits.maxPolyPoints) pairs [x,y]"
        static let path = "1..\(SceneLimits.maxPathCommands) commands starting with M: [\"M\",x,y], [\"L\",x,y], [\"Q\",cx,cy,x,y], [\"C\",c1x,c1y,c2x,c2y,x,y], [\"Z\"]"
        static let grid = "1..\(SceneLimits.maxGridSide) strings of equal length, each 1..\(SceneLimits.maxGridSide) characters"
        static let preset = "omit preset or use \(choices(SceneParticlePreset.allCases))"
        static let seed = "signed 64-bit integer (\(Int64.min)..\(Int64.max)), no decimal or exponent"
        static let particles = "integer 0..\(SceneLimits.maxParticlesPerScene); max \(SceneLimits.maxParticlesPerScene) total across nodes"
        static let particleSize = "0 < value <= \(SceneLimits.maxParticleSize)"
        static let textSize = "\(SceneLimits.minTextSize)..\(SceneLimits.maxTextSize)"
        static let slots = #"{"slot":"productName"}, {"slot":"line","id":"<line id>"}, {"slot":"fact","id":"<fact id>"} or {"slot":"label","name":"<label>"}"#
        static let textLength = "resolved text <=\(SceneLimits.maxTextCharacters) characters per language"
        static let camera = "0..\(SceneLimits.maxCameraKeyframes) keyframes"
        static let cameraScale = "\(SceneLimits.minCameraScale)..\(SceneLimits.maxCameraScale)"
        static let cameraOffset = "\(SceneLimits.cameraOffset.lowerBound)..\(SceneLimits.cameraOffset.upperBound)"
        static let tracks = "0..\(SceneLimits.maxAnimTracks) tracks per node"
        static let keys = "\(SceneLimits.minAnimKeys)..\(SceneLimits.maxAnimKeys) [t,value] pairs per track"
        static let opacity = "\(SceneLimits.unitInterval.lowerBound)..\(SceneLimits.unitInterval.upperBound)"
        static let time = "t strictly increases within \(opacity) (shot-relative)"
        static let amount = "amount 0..\(SceneLimits.maxEffectAmount)"
        static let levels = "integer levels \(SceneLimits.minPosterizeLevels)..\(SceneLimits.maxPosterizeLevels)"
        static let points = "<=\(SceneLimits.maxPointsPerScene) total points (rect 4, ellipse 16, poly all, path M/L=1, Q=2, C=3, Z=0)"
        static let cells = "<=\(SceneLimits.maxGridCellsPerScene) grid cells total"
        static let bytes = "canonical UTF-8 <=\(SceneLimits.maxCanonicalBytes) bytes (\(SceneLimits.maxCanonicalBytes / 1024) KiB)"
    }

    private static func makeSchema() -> [String: Any] {
        let string: [String: Any] = ["type": "string"]
        let number: [String: Any] = ["type": "number"]
        let integer: [String: Any] = ["type": "integer"]

        func closedObject(_ properties: [String: Any], required: [String]) -> [String: Any] {
            ["type": "object", "properties": properties, "required": required, "additionalProperties": false]
        }

        let ease: [String: Any] = ["type": "string", "enum": SceneEase.allCases.map(\.rawValue)]
        let align: [String: Any] = ["type": "string", "enum": SceneTextAlign.allCases.map(\.rawValue)]
        let weight: [String: Any] = ["type": "string", "enum": SceneTextWeight.allCases.map(\.rawValue)]
        let fit: [String: Any] = ["type": "string", "enum": SceneImageFit.allCases.map(\.rawValue)]

        let animationKey: [String: Any] = ["type": "array", "items": ["anyOf": [number, string]]]
        let animationTrack = closedObject([
            "prop": string,
            "keys": ["type": "array", "items": animationKey],
            "ease": ease,
        ], required: ["prop", "keys", "ease"])
        let animation: [String: Any] = ["type": "array", "items": animationTrack]

        let productNameSlot = closedObject([
            "slot": ["type": "string", "enum": ["productName"]],
        ], required: ["slot"])
        let lineSlot = closedObject([
            "slot": ["type": "string", "enum": ["line"]],
            "id": string,
        ], required: ["slot", "id"])
        let factSlot = closedObject([
            "slot": ["type": "string", "enum": ["fact"]],
            "id": string,
        ], required: ["slot", "id"])
        let labelSlot = closedObject([
            "slot": ["type": "string", "enum": ["label"]],
            "name": ["type": "string", "enum": SceneLabel.allCases.map(\.rawValue)],
        ], required: ["slot", "name"])
        let slot: [String: Any] = ["anyOf": [productNameSlot, lineSlot, factSlot, labelSlot]]

        let point: [String: Any] = ["type": "array", "items": number]
        let pathCommand: [String: Any] = ["type": "array", "items": ["anyOf": [string, number]]]
        let points: [String: Any] = ["type": "array", "items": point]
        let pathCommands: [String: Any] = ["type": "array", "items": pathCommand]
        let rows: [String: Any] = ["type": "array", "items": string]
        let colors: [String: Any] = ["type": "object", "additionalProperties": string]

        func node(_ kind: String, required: [String: Any], optional: [String: Any] = [:]) -> [String: Any] {
            var properties = required
            for (key, value) in optional { properties[key] = value }
            properties["id"] = string
            properties["kind"] = ["type": "string", "enum": [kind]]
            properties["depth"] = number
            properties["anim"] = animation
            return closedObject(properties, required: ["id", "kind"] + required.keys.sorted())
        }

        let nodes: [String: Any] = [
            "type": "array",
            "items": [
                "anyOf": [
                    node("rect", required: ["x": number, "y": number, "w": number, "h": number, "fill": string],
                         optional: ["radius": number, "stroke": string, "strokeW": number]),
                    node("gradient", required: ["x": number, "y": number, "w": number, "h": number,
                                                "top": string, "bottom": string]),
                    node("ellipse", required: ["cx": number, "cy": number, "rx": number, "ry": number],
                         optional: ["fill": string, "stroke": string, "strokeW": number]),
                    node("poly", required: ["pts": points],
                         optional: ["fill": string, "stroke": string, "strokeW": number]),
                    node("path", required: ["d": pathCommands],
                         optional: ["fill": string, "stroke": string, "strokeW": number]),
                    node("text", required: ["slot": slot, "x": number, "y": number, "size": number, "color": string],
                         optional: ["align": align, "weight": weight]),
                    node("pixelGrid", required: ["x": number, "y": number, "w": number, "rows": rows, "colors": colors]),
                    node("particles", required: ["seed": integer, "count": integer, "x": number, "y": number,
                                                 "w": number, "h": number, "size": number, "color": string],
                         optional: ["preset": ["type": "string", "enum": SceneParticlePreset.allCases.map(\.rawValue)]]),
                    node("image", required: ["assetDigest": string, "x": number, "y": number, "w": number, "h": number],
                         optional: ["fit": fit]),
                    node("character", required: ["ref": string, "pose": string, "expression": string,
                                                 "x": number, "y": number, "size": number]),
                ],
            ],
        ]

        let cameraKeyframe = closedObject([
            "t": number,
            "scale": number,
            "x": number,
            "y": number,
            "ease": ease,
        ], required: ["t", "scale", "x", "y", "ease"])

        let amountEffect = closedObject([
            "kind": ["type": "string", "enum": amountEffectKinds.map(\.rawValue)],
            "amount": number,
        ], required: ["kind", "amount"])
        let posterizeEffect = closedObject([
            "kind": ["type": "string", "enum": [SceneEffect.Kind.posterize.rawValue]],
            "levels": integer,
        ], required: ["kind", "levels"])
        let effects: [String: Any] = [
            "type": "array",
            "items": ["anyOf": [amountEffect, posterizeEffect]],
        ]

        let background = closedObject(["top": string, "bottom": string], required: ["top", "bottom"])
        let lowres: [String: Any] = ["type": "array", "items": integer]

        return closedObject([
            "version": ["type": "integer", "enum": [SceneLimits.supportedVersion]],
            "style": ["type": "string", "enum": SceneStyle.allCases.map(\.rawValue)],
            "palette": ["type": "array", "items": string],
            "background": background,
            "lowres": lowres,
            "nodes": nodes,
            "camera": ["type": "array", "items": cameraKeyframe],
            "effects": effects,
        ], required: ["version", "style", "palette", "background", "nodes", "effects"])
    }
}
