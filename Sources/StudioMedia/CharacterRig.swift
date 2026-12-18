import CoreGraphics
import Foundation
import StudioCore

private let ink = "#2C2637"
private let paper = "#FFF1D8"

/// Original `host-v1` art. Work in a 240 × 320 design box, y down; left/right are the viewer's.
/// Pose the shoulder → elbow → wrist and hip → knee → ankle chains with absolute degrees from down,
/// positive toward +x. Draw face marks with `facePart` to share the head's chin-pinned transform.
/// `geometry(pose:expression:)` uses approved names; `Geometry.draw` fits the art to a y-down CGContext.
struct CharacterRig {
    private static let size = CGSize(width: 240, height: 320)

    struct Part: Equatable {
        let name: String
        let fill: String
        fileprivate let path: CGPath
        fileprivate var outlined = false

        /// Path vertices and control points, normalized separately by design-box width and height.
        var points: [CGPoint] {
            var points: [CGPoint] = []
            path.applyWithBlock { element in
                let count = switch element.pointee.type {
                case .moveToPoint, .addLineToPoint: 1
                case .addQuadCurveToPoint: 2
                case .addCurveToPoint: 3
                case .closeSubpath: 0
                @unknown default: 0
                }
                for i in 0..<count {
                    let p = element.pointee.points[i]
                    points.append(CGPoint(x: p.x / CharacterRig.size.width, y: p.y / CharacterRig.size.height))
                }
            }
            return points
        }
    }

    struct Geometry: Equatable {
        let fixedTraits: [Part]
        fileprivate let behindBody: [Part]
        fileprivate let inFront: [Part]
        let expression: [Part]
        var pose: [Part] { behindBody + inFront }

        /// Uniform aspect fit, centered in `bounds`. Does not paint a backdrop or change the CTM.
        func draw(in context: CGContext, bounds: CGRect) {
            let scale = min(bounds.width / size.width, bounds.height / size.height)
            guard scale.isFinite, scale > 0, bounds.midX.isFinite, bounds.midY.isFinite else { return }
            context.saveGState()
            defer { context.restoreGState() }
            context.translateBy(x: bounds.midX - size.width * scale / 2, y: bounds.midY - size.height * scale / 2)
            context.scaleBy(x: scale, y: scale)
            context.setLineWidth(2.6)
            context.setLineJoin(.round)
            context.setStrokeColor(color(ink))
            for part in behindBody + fixedTraits + expression + inFront {
                context.beginPath()
                context.addPath(part.path)
                context.setFillColor(color(part.fill))
                context.drawPath(using: part.outlined ? .fillStroke : .fill)
            }
        }
    }

    struct Angles {
        let upper: CGFloat
        let lower: CGFloat
    }

    struct Pose {
        let leftArm: Angles
        let rightArm: Angles
        let leftLeg: Angles
        let rightLeg: Angles
        var leftArmInFront = false
        var rightArmInFront = false
    }

    /// Valid options can be missing while a shipped base is being implemented; never substitute silently.
    enum Issue: Error, Equatable {
        case unavailablePose(String), unavailableExpression(String)
    }

    private let definition: CharacterDefinition
    private let headScale: CGFloat
    private let legLength: CGFloat
    private let shoulderWidth: CGFloat
    private let skin: String
    private let hair: String
    private let top: String
    private let trousers: String
    private let accent: String
    private let topStyle: String
    private let bottomStyle: String
    private var rise: CGFloat { 78 * (1 - legLength) }

    /// Caller resolves the approved definition from canon; no scene-supplied trait overrides.
    init(definition: CharacterDefinition) throws {
        try definition.validate()
        guard let head = definition.proportions["headScale"], let legs = definition.proportions["legLength"],
              let shoulders = definition.proportions["shoulderWidth"], let skin = definition.palette["skin"],
              let hair = definition.palette["hair"], let top = definition.palette["top"],
              let trousers = definition.palette["trousers"], let accent = definition.palette["accent"],
              let topStyle = definition.outfit["top"], let bottomStyle = definition.outfit["bottom"] else {
            throw CanonError.invalidFact
        }
        self.definition = definition
        self.headScale = head
        self.legLength = legs
        self.shoulderWidth = shoulders
        self.skin = skin.uppercased()
        self.hair = hair.uppercased()
        self.top = top.uppercased()
        self.trousers = trousers.uppercased()
        self.accent = accent.uppercased()
        self.topStyle = topStyle
        self.bottomStyle = bottomStyle
    }

    func geometry(pose: String, expression: String) throws -> Geometry {
        guard definition.poses.contains(pose), definition.expressions.contains(expression) else {
            throw CanonError.invalidReference
        }
        guard let pose = Self.pose(named: pose) else { throw Issue.unavailablePose(pose) }
        guard let face = face(named: expression) else { throw Issue.unavailableExpression(expression) }
        return geometry(pose: pose, expression: face)
    }

    static let idle = Pose(leftArm: .init(upper: -21, lower: -8), rightArm: .init(upper: 22, lower: 10),
                           leftLeg: .init(upper: -7, lower: -3), rightLeg: .init(upper: 9, lower: 1))

    // T058 and T059 supply only angles/layer flags and face parts, respectively.
    func geometry(pose: Pose, expression: [Part]) -> Geometry {
        var behindBody = leg(side: -1, angles: pose.leftLeg) + leg(side: 1, angles: pose.rightLeg)
        var inFront: [Part] = []
        let left = arm(side: -1, angles: pose.leftArm)
        let right = arm(side: 1, angles: pose.rightArm)
        if pose.leftArmInFront { inFront += left } else { behindBody += left }
        if pose.rightArmInFront { inFront += right } else { behindBody += right }
        return Geometry(fixedTraits: body() + head(), behindBody: behindBody, inFront: inFront, expression: expression)
    }

    private func body() -> [Part] {
        let bottom: CGPath = if bottomStyle == "skirt" {
            shape { p in
                p.move(87, 187); p.line(153, 187); p.line(168, 235)
                p.curve(147, 246, 95, 246, 72, 235); p.closeSubpath()
            }
        } else {
            shape { p in
                // Overlap the hip caps without drawing a second hem across the moving legs.
                p.move(91, 187); p.line(149, 187); p.line(149, 208)
                p.line(130, 212); p.quad(120, 207, 110, 212)
                p.line(91, 208); p.closeSubpath()
            }
        }
        var parts = [bodyPart("bottom.\(bottomStyle)", trousers, bottom, outlined: bottomStyle == "skirt", stretch: false)]
        if bottomStyle == "skirt" {
            parts.append(bodyPart("bottom.pleat", blend(trousers, with: ink, by: 0.3), shape { p in
                p.move(144, 205); p.line(157, 236); p.quad(151, 238, 142, 239); p.closeSubpath()
            }, stretch: false))
        }
        parts += [
            bodyPart("neck", skin, shape { p in
                p.move(108, 117); p.line(132, 117); p.line(134, 146)
                p.quad(120, 158, 106, 146); p.closeSubpath()
            }, outlined: true, stretch: false),
            bodyPart("top.\(topStyle)", top, shape { p in
                p.move(106, 135); p.quad(120, 151, 134, 135); p.quad(156, 136, 164, 148)
                p.quad(155, 174, 154, 204); p.quad(121, 211, 86, 204)
                p.quad(87, 177, 76, 148); p.quad(83, 137, 106, 135); p.closeSubpath()
            }, outlined: true),
            bodyPart("top.fold", blend(top, with: ink, by: 0.22), shape { p in
                p.move(153, 154); p.quad(146, 181, 145, 197)
                p.quad(126, 206, 88, 198); p.line(89, 203)
                p.quad(122, 209, 153, 203); p.quad(154, 179, 160, 155); p.closeSubpath()
            }),
        ]
        switch topStyle {
        case "apron":
            parts += [
                bodyPart("apron.straps", accent, stroke(5) { p in
                    p.move(97, 142); p.line(104, 166); p.move(143, 142); p.line(136, 166)
                }),
                bodyPart("apron.bib", accent, shape { p in
                    p.move(102, 158); p.quad(120, 161, 138, 158); p.quad(139, 178, 150, 184)
                    p.line(151, 201); p.quad(120, 207, 89, 201); p.line(90, 184)
                    p.quad(101, 178, 102, 158); p.closeSubpath()
                }, outlined: true),
                bodyPart("apron.pocket", blend(accent, with: ink, by: 0.24), shape { p in
                    p.move(108, 182); p.line(132, 182); p.line(132, 190)
                    p.quad(120, 199, 108, 190); p.closeSubpath()
                }),
            ]
        case "jacket":
            parts += [
                bodyPart("jacket.placket", ink, stroke(1.7) { p in p.move(120, 151); p.line(120, 205) }),
                bodyPart("jacket.lapels", blend(top, with: paper, by: 0.32), shape { p in
                    p.move(105, 137); p.line(117, 151); p.line(103, 148); p.closeSubpath()
                    p.move(135, 137); p.line(123, 151); p.line(137, 148); p.closeSubpath()
                }),
            ]
        default:
            parts.append(bodyPart("tee.binding", blend(top, with: paper, by: 0.36), stroke(3) { p in
                p.move(105, 138); p.quad(120, 153, 135, 138)
            }))
        }
        // The four-point enamel pin ties the silhouettes together without a logo or lettering.
        let pinX: CGFloat = topStyle == "apron" ? 120 : 102
        let pinY: CGFloat = topStyle == "apron" ? 170 : 161
        parts.append(bodyPart("top.compass-pin", topStyle == "apron" ? paper : accent, shape { p in
            p.move(pinX, pinY - 6); p.quad(pinX + 2, pinY - 2, pinX + 6, pinY)
            p.quad(pinX + 2, pinY + 2, pinX, pinY + 6); p.quad(pinX - 2, pinY + 2, pinX - 6, pinY)
            p.quad(pinX - 2, pinY - 2, pinX, pinY - 6); p.closeSubpath()
        }))
        return parts
    }

    private func head() -> [Part] {
        let shadow = blend(skin, with: ink, by: 0.22)
        return [
            facePart("head.ear.left", skin, oval(66, 81, 19, 27), outlined: true),
            facePart("head.ear.right", skin, oval(155, 81, 18, 27), outlined: true),
            facePart("head.skin", skin, shape { p in
                p.move(73, 76); p.curve(73, 48, 98, 36, 123, 36); p.curve(154, 36, 167, 54, 167, 83)
                p.line(164, 100); p.curve(161, 118, 142, 130, 120, 130)
                p.curve(93, 130, 74, 114, 73, 95); p.closeSubpath()
            }, outlined: true),
            facePart("head.side-plane", shadow, shape { p in
                p.move(158, 79); p.curve(167, 113, 141, 128, 119, 128)
                p.curve(140, 122, 152, 112, 152, 95); p.closeSubpath()
            }),
            facePart("head.hair", hair, shape { p in
                p.move(72, 87); p.curve(64, 75, 65, 53, 77, 41); p.curve(87, 29, 100, 26, 112, 29)
                p.curve(122, 18, 146, 19, 156, 27); p.quad(164, 32, 165, 43)
                p.curve(181, 48, 180, 76, 164, 90); p.quad(160, 79, 159, 68)
                p.curve(147, 71, 133, 65, 130, 58); p.curve(120, 71, 94, 70, 84, 76)
                p.quad(77, 81, 75, 92); p.closeSubpath()
            }, outlined: true),
            facePart("head.hair-sheen", blend(hair, with: paper, by: 0.26), shape { p in
                p.move(78, 61); p.curve(83, 43, 104, 36, 123, 38); p.quad(138, 27, 152, 36)
                p.curve(139, 34, 134, 45, 121, 44); p.curve(105, 43, 92, 49, 78, 61); p.closeSubpath()
            }),
            facePart("head.cheek.left", blend(skin, with: "#C15A53", by: 0.42), oval(82, 99, 12, 5)),
            facePart("head.cheek.right", blend(skin, with: "#C15A53", by: 0.42), oval(143, 99, 12, 5)),
        ]
    }

    var faceInk: String {
        let (r, g, b) = channels(skin)
        return 0.2126 * r + 0.7152 * g + 0.0722 * b < 100 ? paper : ink
    }

    func neutralFace() -> [Part] {
        let eyeGlint = faceInk == ink ? paper : ink
        return [
            facePart("face.brows", faceInk, stroke(2.2) { p in
                p.move(92, 81); p.quad(98, 77, 104, 80); p.move(134, 80); p.quad(141, 76, 146, 81)
            }),
            facePart("face.eye.left", faceInk, oval(94, 85, 8, 13)),
            facePart("face.eye.right", faceInk, oval(136, 85, 8, 13)),
            facePart("face.eye-glint.left", eyeGlint, oval(96, 87, 2.6, 3.2)),
            facePart("face.eye-glint.right", eyeGlint, oval(138, 87, 2.6, 3.2)),
            facePart("face.nose", blend(skin, with: ink, by: 0.36), stroke(1.8) { p in
                p.move(119, 93); p.quad(114, 101, 121, 101)
            }),
            facePart("face.mouth", faceInk, stroke(2.4) { p in p.move(109, 110); p.quad(119, 119, 131, 109) }),
        ]
    }

    private func arm(side: CGFloat, angles: Angles) -> [Part] {
        let sideName = side < 0 ? "left" : "right"
        let shoulder = CGPoint(x: 120 + side * 37 * shoulderWidth, y: 148 + rise)
        let elbow = step(from: shoulder, length: 31, angle: angles.upper)
        let wrist = step(from: elbow, length: 27, angle: angles.lower)
        let hand = step(from: wrist, length: 5, angle: angles.lower)
        let jacket = topStyle == "jacket"
        let sleeveEnd = jacket ? wrist : step(from: shoulder, length: 17, angle: angles.upper)
        return [
            Part(name: "arm.\(sideName).skin", fill: skin, path: tube(11, [shoulder, elbow, wrist]), outlined: true),
            Part(name: "arm.\(sideName).hand", fill: skin, path: oval(hand.x - 7, hand.y - 9, 14, 18), outlined: true),
            Part(name: "arm.\(sideName).sleeve", fill: top,
                 path: tube(17, jacket ? [shoulder, elbow, sleeveEnd] : [shoulder, sleeveEnd]), outlined: true),
            Part(name: "arm.\(sideName).cuff", fill: blend(top, with: paper, by: 0.33),
                 path: tube(7, [step(from: sleeveEnd, length: -5, angle: jacket ? angles.lower : angles.upper), sleeveEnd])),
        ]
    }

    private func leg(side: CGFloat, angles: Angles) -> [Part] {
        let sideName = side < 0 ? "left" : "right"
        let hip = CGPoint(x: 120 + side * 19, y: 209 + rise)
        let knee = step(from: hip, length: 38 * legLength, angle: angles.upper)
        let ankle = step(from: knee, length: 40 * legLength, angle: angles.lower)
        let hem = step(from: ankle, length: -7, angle: angles.lower)
        let skirt = bottomStyle == "skirt"
        let toe = ankle.x + side * 10
        let y = ankle.y
        return [
            Part(name: "leg.\(sideName).\(skirt ? "skin" : "trousers")", fill: skirt ? skin : trousers,
                 path: tube(skirt ? 12 : 20, [hip, knee, ankle]), outlined: true),
            Part(name: "leg.\(sideName).hem", fill: blend(skirt ? skin : trousers, with: paper, by: 0.28),
                 path: tube(5, [hem, ankle])),
            Part(name: "shoe.\(sideName)", fill: ink, path: shape { p in
                p.move(ankle.x - side * 8, y - 3); p.quad(ankle.x, y - 7, ankle.x + side * 7, y - 3)
                p.curve(toe + side * 14, y - 2, toe + side * 16, y + 10, toe + side * 10, y + 12)
                p.line(ankle.x - side * 7, y + 12); p.quad(ankle.x - side * 11, y + 10, ankle.x - side * 8, y - 3)
                p.closeSubpath()
            }),
            Part(name: "shoe.\(sideName).trim", fill: accent, path: stroke(2.5) { p in
                p.move(toe - side * 2, y + 4); p.quad(toe + side * 6, y + 1, toe + side * 10, y + 6)
            }),
        ]
    }

    /// Art is authored against the default head, then uniformly scaled about the chin (120, 130).
    func facePart(_ name: String, _ fill: String, _ path: CGPath, outlined: Bool = false) -> Part {
        let transform = CGAffineTransform(a: headScale, b: 0, c: 0, d: headScale,
                                          tx: 120 * (1 - headScale), ty: 130 * (1 - headScale) + rise)
        return Part(name: name, fill: fill, path: shape { $0.addPath(path, transform: transform) }, outlined: outlined)
    }

    private func bodyPart(_ name: String, _ fill: String, _ path: CGPath, outlined: Bool = false,
                          stretch: Bool = true) -> Part {
        // Widen about the sternum, the same axis used for the shoulder pivots.
        let scale = stretch ? shoulderWidth : 1
        let transform = CGAffineTransform(a: scale, b: 0, c: 0, d: 1, tx: 120 * (1 - scale), ty: rise)
        return Part(name: name, fill: fill, path: shape { $0.addPath(path, transform: transform) }, outlined: outlined)
    }
}

private func step(from point: CGPoint, length: CGFloat, angle: CGFloat) -> CGPoint {
    let radians = angle * .pi / 180
    return CGPoint(x: point.x + length * sin(radians), y: point.y + length * cos(radians))
}

private func tube(_ width: CGFloat, _ points: [CGPoint]) -> CGPath {
    stroke(width) { p in p.addLines(between: points) }
}

func shape(_ draw: (CGMutablePath) -> Void) -> CGPath {
    let path = CGMutablePath()
    draw(path)
    return path
}

func stroke(_ width: CGFloat, _ draw: (CGMutablePath) -> Void) -> CGPath {
    shape(draw).copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 1)
}

func oval(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGPath {
    CGPath(ellipseIn: CGRect(x: x, y: y, width: w, height: h), transform: nil)
}

extension CGMutablePath {
    func move(_ x: CGFloat, _ y: CGFloat) { move(to: CGPoint(x: x, y: y)) }
    func line(_ x: CGFloat, _ y: CGFloat) { addLine(to: CGPoint(x: x, y: y)) }
    func quad(_ cx: CGFloat, _ cy: CGFloat, _ x: CGFloat, _ y: CGFloat) {
        addQuadCurve(to: CGPoint(x: x, y: y), control: CGPoint(x: cx, y: cy))
    }
    func curve(_ ax: CGFloat, _ ay: CGFloat, _ bx: CGFloat, _ by: CGFloat, _ x: CGFloat, _ y: CGFloat) {
        addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: ax, y: ay), control2: CGPoint(x: bx, y: by))
    }
}

private func channels(_ hex: String) -> (CGFloat, CGFloat, CGFloat) {
    let rgb = UInt32(hex.dropFirst(), radix: 16) ?? 0
    return (CGFloat((rgb >> 16) & 255), CGFloat((rgb >> 8) & 255), CGFloat(rgb & 255))
}

private func color(_ hex: String) -> CGColor {
    let (r, g, b) = channels(hex)
    return CGColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: 1)
}

private func blend(_ base: String, with tint: String, by amount: CGFloat) -> String {
    let (r, g, b) = channels(base)
    let (tr, tg, tb) = channels(tint)
    func mix(_ a: CGFloat, _ b: CGFloat) -> Int { Int((a + (b - a) * amount).rounded()) }
    return String(format: "#%02X%02X%02X", mix(r, tr), mix(g, tg), mix(b, tb))
}

/// Pinned approved-character art exposed to lightweight pane previews without exposing the rig builder.
public struct CharacterPreviewPart {
    public let fill: String
    public let path: CGPath
    public let outlined: Bool
}

public enum CharacterPreviewArt {
    public static let outlineColor = ink

    /// Draw-order parts for one approved pose and expression, in the 240 × 320 rig design box.
    public static func parts(definition: CharacterDefinition, pose: String, expression: String) throws -> [CharacterPreviewPart] {
        let geometry = try CharacterRig(definition: definition).geometry(pose: pose, expression: expression)
        return (geometry.behindBody + geometry.fixedTraits + geometry.expression + geometry.inFront).map { part in
            CharacterPreviewPart(fill: part.fill, path: part.path, outlined: part.outlined)
        }
    }
}
