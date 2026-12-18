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
    You write ONE SceneV1 JSON object for a vertical 1080x1920 video frame (9:16). Output ONLY the JSON object: no prose, no code fence, and no keys outside those listed below.
    Coordinates: x is a fraction of canvas width and y is a fraction of canvas height (origin top-left, y down). A square of side s (fraction of width) has height s*0.5625 (fraction of height). Sizes marked "of width" are fractions of canvas width. Colours are "#RRGGBB", "#RRGGBBAA" or palette refs "p0".."pN" (index into palette).

    Top-level keys (no others): version(=1), style("pixel"|"flat"|"motion"|"review"), palette[0..32 hex colours], background{top,bottom}, lowres[w,h] (optional; required for pixel), nodes[1..400], camera (optional), effects (optional, at most 6).
    lowres: draw at a low resolution and upscale with nearest-neighbour (true pixel art, no antialiasing). Allowed pairs: [54,96], [108,192], [135,240], [216,384].
    Style: pixel uses lowres and pixelGrid sprites; flat uses solid shapes with optional outlines; motion adds camera and keyframe motion; review is a product layout built from shapes plus text slots.

    Nodes (draw order = array order, unique ids; common keys id, kind, optional depth 0..1, optional anim):
    - rect: x,y,w,h, fill, radius(of width), stroke, strokeW(of width)
    - gradient: x,y,w,h, top, bottom (vertical gradient)
    - ellipse: cx,cy,rx,ry (rx of width, ry of height), fill, stroke, strokeW
    - poly: pts[[x,y],...>=3], fill, stroke, strokeW
    - path: d[["M",x,y],["L",x,y],["Q",cx,cy,x,y],["C",c1x,c1y,c2x,c2y,x,y],["Z"]], fill, stroke, strokeW
    - text: slot, x, y(baseline), size(of width), color, align(left|center|right), weight(regular|bold); NO literal text key
    - pixelGrid: x, y, w(of width, total grid width; cells are square), rows[equal-length strings, <=128x128], colors{char:color}; chars missing from colors are transparent
    - particles: preset, seed(integer), count(<=2000), x,y,w,h(region), size(of width, <=0.08), color
    - image: assetDigest, x,y,w,h, fit("cover"|"contain"); admitted photo only, no URL or path
    - character: ref(approved character name), pose, expression, x, y, size; only approved poses and expressions, no trait overrides

    Text slots only: {"slot":"productName"}, {"slot":"line","id":"<script line id>"}, {"slot":"fact","id":"<fact id>"}, {"slot":"label","name":"price|pros|cons|rating|verdict|..."}; label names come from the fixed bilingual list. Resolved text per slot must be <=140 characters.

    Animation: camera [{t,scale,x,y,ease}] optional (increasing t in 0..1, at most 16 keyframes, scale 0.5..3, x/y -1..1). Node anim: [{prop,keys:[[t,value],...],ease}] (at most 8 tracks per node, 2..16 keys, increasing t in 0..1, ease linear|in|out|inOut; prop depends on kind: geometry keys for that kind (x, y, cx, cy, w, h, rx, ry, size where supported), scale, rotation, opacity, or fill for filled shapes). t is shot-relative.

    Effects: {kind:"vignette"|"grain"|"scanlines"|"bloom", amount 0..1} or {kind:"posterize", levels 2..16}; at most 6.

    Limits: <=400 nodes, <=64 path commands per path, <=8000 total points (rect 4, ellipse 16), pixel grids <=128x128 and <=20000 grid cells total, <=2000 particles, <=6 effects, canonical scene <=64 KiB. Keep everything inside the canvas, keep text inside 6% safe margins with contrast at least 4.5:1, and use layered composition, a coherent palette and clear silhouettes. Do not write code or SVG; only the JSON object.
    """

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
                         optional: ["preset": string]),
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
            "kind": ["type": "string", "enum": ["vignette", "grain", "scanlines", "bloom"]],
            "amount": number,
        ], required: ["kind", "amount"])
        let posterizeEffect = closedObject([
            "kind": ["type": "string", "enum": ["posterize"]],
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
