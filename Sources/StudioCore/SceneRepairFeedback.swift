import Foundation

/// One repair item per distinct reason and constraint, retaining every exact JSON path.
package struct SceneRepairFeedback: Encodable, Sendable {
    let reason: SceneRefusalReason
    let allowed: String
    var paths: [String]

    private struct Group: Hashable {
        let reason: SceneRefusalReason
        let allowed: String
    }

    package static func summarize(_ report: ValidationReport, previousScene: String) -> [Self] {
        let object = (try? JSONSerialization.jsonObject(with: Data(previousScene.utf8))) as? [String: Any]
        let nodes = object?["nodes"] as? [Any] ?? []
        var feedback: [Self] = []
        var groups: [Group: Int] = [:]
        var paths: [Int: Set<String>] = [:]
        for issue in report.issues {
            let original = issue.path
            let field = original == "$" ? "" : (original.hasPrefix("$.") ? String(original.dropFirst(2)) : original)
            let path = field.isEmpty ? "$" : "$.\(field)"
            let allowed = guidance(issue, field: field, nodes: nodes)
            let key = Group(reason: issue.reason, allowed: allowed)
            if let index = groups[key] {
                if paths[index, default: []].insert(path).inserted { feedback[index].paths.append(path) }
            } else {
                groups[key] = feedback.count
                paths[feedback.count] = [path]
                feedback.append(Self(reason: issue.reason, allowed: allowed, paths: [path]))
            }
        }
        return feedback
    }

    private static func guidance(_ issue: ValidationReport.Issue, field: String, nodes: [Any]) -> String {
        typealias Rule = SceneSchema.Rule
        switch issue.reason {
        case .unsupportedVersion: return "version \(SceneLimits.supportedVersion)"
        case .duplicateID: return Rule.id
        case .tooManyNodes: return Rule.nodes
        case .pathTooLong: return Rule.path
        case .tooManyPoints: return Rule.points
        case .tooManyParticles: return Rule.particles
        case .tooManyEffects: return Rule.effects
        case .sceneTooLarge:
            return "\(Rule.bytes); JSON depth <=\(SceneLimits.maxJSONDepth); raw reply <=\(SceneSchema.maxReplyBytes / 1024) KiB"
        case .textTooLong: return "\(Rule.textLength); choose a shorter approved slot"
        case .textSource: return Rule.slots
        case .costOverBudget, .deadlineExceeded: return "\(SceneSchema.costLimits); simplify using the render budget above"
        case .styleNotReleased: return "use the requested, released style"
        case .badColor: return field.hasPrefix("palette[") ? "#RRGGBB or #RRGGBBAA" : Rule.color
        case .gridTooLarge: return field == "nodes" ? Rule.cells : Rule.grid
        default: break
        }

        let parts = field.split { $0 == "." || $0 == "[" || $0 == "]" }
        let shape = field.replacingOccurrences(of: #"\[\d+\]"#, with: "[]", options: .regularExpression)
        func item(_ array: [Any]?, at component: Int) -> [String: Any]? {
            guard let array, parts.indices.contains(component), let index = Int(parts[component]),
                  array.indices.contains(index) else { return nil }
            return array[index] as? [String: Any]
        }
        let node = parts.first == "nodes" ? item(nodes, at: 1) : nil
        let kind = (node?["kind"] as? String).flatMap(SceneNode.Kind.init(rawValue:))
        let track = item(node?["anim"] as? [Any], at: 3)

        switch shape {
        case "version": return "version \(SceneLimits.supportedVersion)"
        case "style": return SceneSchema.choices(SceneStyle.allCases)
        case "palette": return Rule.palette
        case "lowres", "lowres[]": return Rule.lowres
        case "nodes": return Rule.nodes
        case "nodes[].kind", "nodes[]": return SceneSchema.choices(SceneNode.Kind.allCases)
        case "nodes[].preset": return Rule.preset
        case "nodes[].align": return SceneSchema.choices(SceneTextAlign.allCases)
        case "nodes[].weight": return SceneSchema.choices(SceneTextWeight.allCases)
        case "nodes[].fit": return SceneSchema.choices(SceneImageFit.allCases)
        case "nodes[].slot", "nodes[].slot.slot": return Rule.slots
        case "nodes[].slot.name": return SceneSchema.choices(SceneLabel.allCases)
        case "nodes[].slot.id": return "use a supplied line or fact ID, or choose another slot"
        case "nodes[].ref": return "use an approved character name or omit the character"
        case "nodes[].pose", "nodes[].expression": return "use the chosen character's approved pose or expression IDs"
        case "nodes[].assetDigest": return "use an admitted photo digest (export requires cleared rights), or omit the image"
        case "nodes[].id": return Rule.id
        case "nodes[].depth": return Rule.depth
        case "nodes[].x", "nodes[].y", "nodes[].cx", "nodes[].cy", "nodes[].pts[][]", "nodes[].d[][]":
            return Rule.coordinate
        case "nodes[].w", "nodes[].h", "nodes[].rx", "nodes[].ry": return Rule.size
        case "nodes[].size": return sizeRule(for: kind)
        case "nodes[].radius": return Rule.radius
        case "nodes[].strokeW": return Rule.stroke
        case "nodes[].pts": return Rule.poly
        case "nodes[].pts[]": return "[x,y], each coordinate \(Rule.coordinate)"
        case "nodes[].d", "nodes[].d[]": return Rule.path
        case "nodes[].rows", "nodes[].rows[]": return Rule.grid
        case "nodes[].seed": return Rule.seed
        case "nodes[].count": return Rule.particles
        case "nodes[].anim": return Rule.tracks
        case "nodes[].anim[].prop": return kind?.animationProperties.joined(separator: "|") ?? "use the listed props for this node kind"
        case "nodes[].anim[].keys": return Rule.keys
        case "nodes[].anim[].keys[]": return "one [t,value] pair; \(Rule.time)"
        case "nodes[].anim[].keys[][]":
            if parts.last == "0" { return Rule.time }
            switch track?["prop"] as? String {
            case "fill": return Rule.color
            case "opacity": return Rule.opacity
            case "x", "y", "cx", "cy": return Rule.coordinate
            case "w", "h", "rx", "ry", "scale": return Rule.size
            case "size": return sizeRule(for: kind)
            default: return "use the listed values for this prop; rotation takes finite radians"
            }
        case "camera": return Rule.camera
        case "camera[].t": return Rule.time
        case "camera[].x", "camera[].y": return Rule.cameraOffset
        case "camera[].scale": return Rule.cameraScale
        case "camera[].ease", "nodes[].anim[].ease": return SceneSchema.choices(SceneEase.allCases)
        case "effects": return Rule.effects
        case "effects[]", "effects[].kind": return SceneSchema.choices(SceneEffect.Kind.allCases)
        case "effects[].amount": return Rule.amount
        case "effects[].levels": return Rule.levels
        default:
            if issue.reason == .badReference { return Rule.color }
            if issue.reason == .badNumber { return "use a finite JSON number in the listed field range" }
            return "use only the listed fields and types, include required fields, and do not repeat keys"
        }
    }

    private static func sizeRule(for kind: SceneNode.Kind?) -> String {
        switch kind {
        case .text: SceneSchema.Rule.textSize
        case .particles: SceneSchema.Rule.particleSize
        default: SceneSchema.Rule.size
        }
    }
}
