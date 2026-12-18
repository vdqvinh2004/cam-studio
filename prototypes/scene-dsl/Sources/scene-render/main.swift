// Throwaway SceneV1 renderer. Input = JSON data only; nothing is ever executed.
// usage: scene-render in.json out.png   (prints validation errors / timing; exit 1 on reject)
import Foundation
import CoreGraphics
import CoreText
import CoreImage
import ImageIO
import UniformTypeIdentifiers

// MARK: caps
enum Caps {
    static let nodes = 400, vertices = 8000, cells = 20000, text = 140, particles = 2000
    static let effects = 6, palette = 32, gridSide = 128
    static let budgetSeconds = Double(ProcessInfo.processInfo.environment["SCENE_BUDGET"] ?? "") ?? 5.0
    static let lowresMin = 54, lowresMax = 540
}
struct Reject: Error, CustomStringConvertible { let description: String; init(_ s: String) { description = s } }

// MARK: strict decode (allow-list of keys per kind, unknown => reject)
let nodeKeys: [String: Set<String>] = [
    "rect": ["kind","x","y","w","h","fill","radius","stroke","strokeW"],
    "gradient": ["kind","x","y","w","h","top","bottom"],
    "ellipse": ["kind","cx","cy","rx","ry","fill","stroke","strokeW"],
    "poly": ["kind","pts","fill","stroke","strokeW"],
    "path": ["kind","d","fill","stroke","strokeW"],
    "text": ["kind","text","x","y","size","color","align","weight"],
    "pixelGrid": ["kind","x","y","w","rows","colors"],
    "particles": ["kind","seed","count","x","y","w","h","size","color"],
]
let topKeys: Set<String> = ["version","palette","background","lowres","nodes","effects"]
let effectKeys: [String: Set<String>] = [
    "vignette": ["kind","amount"], "grain": ["kind","amount"], "scanlines": ["kind","amount"],
    "posterize": ["kind","levels"], "bloom": ["kind","amount"],
]

struct Scene {
    var palette: [String]; var bgTop: String; var bgBottom: String
    var lowres: (Int, Int)?; var nodes: [[String: Any]]; var effects: [[String: Any]]
}

func num(_ d: [String: Any], _ k: String, _ def: Double? = nil, _ lo: Double = -2, _ hi: Double = 3) throws -> Double {
    guard let v = d[k] else { if let def { return def }; throw Reject("missing '\(k)'") }
    guard let n = (v as? NSNumber), CFGetTypeID(n) != CFBooleanGetTypeID() else { throw Reject("'\(k)' not a number") }
    let x = n.doubleValue
    guard x.isFinite, x >= lo, x <= hi else { throw Reject("'\(k)'=\(x) out of [\(lo),\(hi)]") }
    return x
}

func parseColor(_ s: String, _ palette: [String]) throws -> CGColor {
    var hex = s
    if s.hasPrefix("p"), let i = Int(s.dropFirst()) {
        guard i >= 0, i < palette.count else { throw Reject("palette ref \(s) out of range") }
        hex = palette[i]
    }
    guard hex.hasPrefix("#"), [7, 9].contains(hex.count), let v = UInt64(hex.dropFirst(), radix: 16) else { throw Reject("bad color '\(s)'") }
    let a: CGFloat, r: CGFloat, g: CGFloat, b: CGFloat
    if hex.count == 9 { r = CGFloat((v >> 24) & 255)/255; g = CGFloat((v >> 16) & 255)/255; b = CGFloat((v >> 8) & 255)/255; a = CGFloat(v & 255)/255 }
    else { r = CGFloat((v >> 16) & 255)/255; g = CGFloat((v >> 8) & 255)/255; b = CGFloat(v & 255)/255; a = 1 }
    return CGColor(srgbRed: r, green: g, blue: b, alpha: a)
}

func validate(_ data: Data) throws -> Scene {
    guard let top = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Reject("not a JSON object") }
    if let bad = Set(top.keys).subtracting(topKeys).first { throw Reject("unknown top key '\(bad)'") }
    guard (top["version"] as? Int) == 1 else { throw Reject("version must be 1") }
    let palette = top["palette"] as? [String] ?? []
    guard palette.count <= Caps.palette else { throw Reject("palette > \(Caps.palette)") }
    for p in palette { _ = try parseColor(p, []) }
    var bgTop = "#000000", bgBottom = "#000000"
    if let bg = top["background"] as? [String: Any] {
        if let bad = Set(bg.keys).subtracting(["top","bottom"]).first { throw Reject("unknown background key '\(bad)'") }
        bgTop = bg["top"] as? String ?? bgTop; bgBottom = bg["bottom"] as? String ?? bgTop
        _ = try parseColor(bgTop, palette); _ = try parseColor(bgBottom, palette)
    }
    var lowres: (Int, Int)?
    if let l = top["lowres"] as? [Int] {
        guard l.count == 2, l[0] >= Caps.lowresMin, l[0] <= Caps.lowresMax, l[1] >= Caps.lowresMin, l[1] <= Caps.lowresMax,
              1080 % l[0] == 0, 1920 % l[1] == 0, 1080 / l[0] == 1920 / l[1] else { throw Reject("lowres must be [w,h] dividing 1080x1920 by the same integer, \(Caps.lowresMin)...\(Caps.lowresMax)") }
        lowres = (l[0], l[1])
    }
    guard let nodes = top["nodes"] as? [[String: Any]] else { throw Reject("nodes missing") }
    guard nodes.count <= Caps.nodes else { throw Reject("nodes \(nodes.count) > \(Caps.nodes)") }
    var verts = 0, cells = 0, parts = 0
    for (i, n) in nodes.enumerated() {
        let at = "node[\(i)]"
        guard let kind = n["kind"] as? String, let allowed = nodeKeys[kind] else { throw Reject("\(at): unknown kind") }
        if let bad = Set(n.keys).subtracting(allowed).first { throw Reject("\(at) \(kind): unknown key '\(bad)'") }
        do {
            for k in ["fill","stroke","color","top","bottom"] { if let c = n[k] { guard let s = c as? String else { throw Reject("'\(k)' not string") }; _ = try parseColor(s, palette) } }
            switch kind {
            case "rect", "gradient": for k in ["x","y","w","h"] { _ = try num(n, k) }; verts += 4
            case "ellipse": for k in ["cx","cy","rx","ry"] { _ = try num(n, k) }; verts += 16
            case "poly":
                guard let pts = n["pts"] as? [[Double]], pts.count >= 3, pts.count <= 256, pts.allSatisfy({ $0.count == 2 && $0.allSatisfy { $0.isFinite && $0 > -2 && $0 < 3 } }) else { throw Reject("bad pts") }
                verts += pts.count
            case "path":
                guard let d = n["d"] as? [[Any]], d.count <= 256 else { throw Reject("bad d or path > 256 commands") }
                let arity = ["M": 2, "L": 2, "Q": 4, "C": 6, "Z": 0]
                for c in d {
                    guard let op = c.first as? String, let a = arity[op], c.count == a + 1 else { throw Reject("bad path cmd") }
                    for v in c.dropFirst() { guard let x = (v as? NSNumber)?.doubleValue, x.isFinite, x > -2, x < 3 else { throw Reject("bad path number") } }
                    verts += max(1, a / 2)
                }
            case "text":
                guard let t = n["text"] as? String, t.count <= Caps.text else { throw Reject("text > \(Caps.text)") }
                _ = try num(n, "x"); _ = try num(n, "y"); _ = try num(n, "size", nil, 0.005, 0.5)
            case "pixelGrid":
                guard let rows = n["rows"] as? [String], !rows.isEmpty, rows.count <= Caps.gridSide, rows.allSatisfy({ $0.count == rows[0].count && $0.count <= Caps.gridSide }) else { throw Reject("grid must be rectangular <= \(Caps.gridSide)") }
                guard let cm = n["colors"] as? [String: String] else { throw Reject("grid colors missing") }
                for (_, c) in cm { _ = try parseColor(c, palette) }
                cells += rows.count * rows[0].count; _ = try num(n, "x"); _ = try num(n, "y"); _ = try num(n, "w", nil, 0.01, 3)
            case "particles":
                parts += Int(try num(n, "count", nil, 0, Double(Caps.particles))); _ = try num(n, "seed", 0, 0, 1e9)
            default: break
            }
        } catch let r as Reject { throw Reject("\(at) \(kind): \(r)") }
    }
    guard verts <= Caps.vertices else { throw Reject("vertices \(verts) > \(Caps.vertices)") }
    guard cells <= Caps.cells else { throw Reject("grid cells \(cells) > \(Caps.cells)") }
    guard parts <= Caps.particles else { throw Reject("particles \(parts) > \(Caps.particles)") }
    let effects = top["effects"] as? [[String: Any]] ?? []
    guard effects.count <= Caps.effects else { throw Reject("effects > \(Caps.effects)") }
    for e in effects {
        guard let k = e["kind"] as? String, let allowed = effectKeys[k] else { throw Reject("unknown effect") }
        if let bad = Set(e.keys).subtracting(allowed).first { throw Reject("effect \(k): unknown key '\(bad)'") }
        _ = try num(e, "amount", 0.3, 0, 1)
    }
    return Scene(palette: palette, bgTop: bgTop, bgBottom: bgBottom, lowres: lowres, nodes: nodes, effects: effects)
}

// MARK: render
struct LCG { var s: UInt64; mutating func next() -> Double { s = s &* 6364136223846793005 &+ 1442695040888963407; return Double(s >> 11) / Double(1 << 53) } }

let trace = ProcessInfo.processInfo.environment["SCENE_TRACE"] != nil
var traceMax: [String: Double] = [:]
func note(_ k: String, _ t0: Date) { guard trace else { return }; let ms = Date().timeIntervalSince(t0) * 1000; traceMax[k] = max(traceMax[k] ?? 0, ms) }

func render(_ sc: Scene, start: Date) throws -> CGImage {
    let FW = 1080, FH = 1920
    let (W, H) = sc.lowres ?? (FW, FH)
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    guard let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw Reject("ctx") }
    let lowres = sc.lowres != nil
    ctx.setShouldAntialias(!lowres); ctx.setAllowsAntialiasing(!lowres)
    ctx.translateBy(x: 0, y: CGFloat(H)); ctx.scaleBy(x: 1, y: -1) // y down
    let w = Double(W), h = Double(H)
    func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * w, y: y * h) }
    func col(_ s: String) -> CGColor { (try? parseColor(s, sc.palette)) ?? CGColor(gray: 0, alpha: 1) }
    func strokeFill(_ n: [String: Any], _ path: CGPath) {
        ctx.addPath(path)
        let f = (n["fill"] as? String).map(col), s = (n["stroke"] as? String).map(col)
        if let f { ctx.setFillColor(f) }
        if let s { ctx.setStrokeColor(s); ctx.setLineWidth(CGFloat((n["strokeW"] as? Double ?? 0.004) * w)); ctx.setLineJoin(.round); ctx.setLineCap(.round) }
        switch (f != nil, s != nil) { case (true, true): ctx.drawPath(using: .fillStroke); case (true, false): ctx.fillPath(); case (false, true): ctx.strokePath(); default: ctx.beginPath() }
    }
    func grad(_ r: CGRect, _ t: String, _ b: String) {
        let g = CGGradient(colorsSpace: cs, colors: [col(t), col(b)] as CFArray, locations: [0, 1])!
        ctx.saveGState(); ctx.clip(to: r)
        ctx.drawLinearGradient(g, start: CGPoint(x: r.midX, y: r.minY), end: CGPoint(x: r.midX, y: r.maxY), options: [])
        ctx.restoreGState()
    }
    grad(CGRect(x: 0, y: 0, width: w, height: h), sc.bgTop, sc.bgBottom)
    for n in sc.nodes {
        let ns = Date(); defer { note("node:" + (n["kind"] as! String), ns) }
        if Date().timeIntervalSince(start) > Caps.budgetSeconds { throw Reject("render time budget \(Caps.budgetSeconds)s exceeded") }
        let g = { (k: String, d: Double) -> Double in (n[k] as? NSNumber)?.doubleValue ?? d }
        switch n["kind"] as! String {
        case "rect":
            let r = CGRect(x: g("x",0)*w, y: g("y",0)*h, width: g("w",0)*w, height: g("h",0)*h)
            let rad = min(g("radius",0)*w, min(r.width, r.height)/2)
            strokeFill(n, CGPath(roundedRect: r, cornerWidth: rad, cornerHeight: rad, transform: nil))
        case "gradient":
            grad(CGRect(x: g("x",0)*w, y: g("y",0)*h, width: g("w",1)*w, height: g("h",1)*h), n["top"] as? String ?? "#000000", n["bottom"] as? String ?? "#000000")
        case "ellipse":
            strokeFill(n, CGPath(ellipseIn: CGRect(x: (g("cx",0)-g("rx",0))*w, y: g("cy",0)*h-g("ry",0)*h, width: 2*g("rx",0)*w, height: 2*g("ry",0)*h), transform: nil))
        case "poly":
            let p = CGMutablePath(); let pts = n["pts"] as! [[Double]]
            p.move(to: pt(pts[0][0], pts[0][1])); for q in pts.dropFirst() { p.addLine(to: pt(q[0], q[1])) }; p.closeSubpath()
            strokeFill(n, p)
        case "path":
            let p = CGMutablePath()
            for c in n["d"] as! [[Any]] {
                let v = c.dropFirst().map { ($0 as! NSNumber).doubleValue }
                switch c[0] as! String {
                case "M": p.move(to: pt(v[0], v[1])); case "L": p.addLine(to: pt(v[0], v[1]))
                case "Q": p.addQuadCurve(to: pt(v[2], v[3]), control: pt(v[0], v[1]))
                case "C": p.addCurve(to: pt(v[4], v[5]), control1: pt(v[0], v[1]), control2: pt(v[2], v[3]))
                default: p.closeSubpath()
                }
            }
            strokeFill(n, p)
        case "text":
            let size = g("size", 0.05) * w
            let weight = (n["weight"] as? String) == "bold" ? "HelveticaNeue-Bold" : "HelveticaNeue"
            let font = CTFontCreateWithName(weight as CFString, size, nil)
            let attr = NSAttributedString(string: n["text"] as! String, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font, NSAttributedString.Key(kCTForegroundColorAttributeName as String): col(n["color"] as? String ?? "#FFFFFF")])
            let line = CTLineCreateWithAttributedString(attr)
            let tw = CTLineGetTypographicBounds(line, nil, nil, nil)
            let a = n["align"] as? String ?? "center"
            let x = g("x",0.5)*w - (a == "center" ? tw/2 : a == "right" ? tw : 0)
            ctx.saveGState(); ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1); ctx.textPosition = CGPoint(x: x, y: g("y",0.5)*h)
            CTLineDraw(line, ctx); ctx.restoreGState()
        case "pixelGrid":
            let rows = n["rows"] as! [String]; let cm = n["colors"] as! [String: String]
            let cw = g("w",0.1)*w / Double(rows[0].count)
            for (ry, row) in rows.enumerated() { for (rx, ch) in row.enumerated() {
                guard let c = cm[String(ch)] else { continue }
                ctx.setFillColor(col(c))
                ctx.fill(CGRect(x: g("x",0)*w + Double(rx)*cw, y: g("y",0)*h + Double(ry)*cw, width: cw + (lowres ? 0 : 0.6), height: cw + (lowres ? 0 : 0.6)))
            } }
        case "particles":
            var r = LCG(s: UInt64(g("seed",0)) &+ 1); let c = col(n["color"] as? String ?? "#FFFFFF")
            ctx.setFillColor(c)
            for _ in 0..<Int(g("count",0)) {
                let s = g("size",0.004) * w * (0.5 + r.next())
                ctx.fillEllipse(in: CGRect(x: (g("x",0) + r.next()*g("w",1))*w, y: (g("y",0) + r.next()*g("h",1))*h, width: s, height: s))
            }
        default: break
        }
    }
    guard var img = ctx.makeImage() else { throw Reject("makeImage") }
    // upscale (nearest for lowres)
    if lowres {
        let up = CGContext(data: nil, width: FW, height: FH, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        up.interpolationQuality = .none; up.draw(img, in: CGRect(x: 0, y: 0, width: FW, height: FH)); img = up.makeImage()!
    }
    // effects
    let ci = CIContext()
    for e in sc.effects {
        let es = Date(); defer { note("effect:" + (e["kind"] as! String), es) }
        let amt = (e["amount"] as? NSNumber)?.doubleValue ?? 0.3
        switch e["kind"] as! String {
        case "scanlines", "grain":
            let c = CGContext(data: nil, width: FW, height: FH, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.draw(img, in: CGRect(x: 0, y: 0, width: FW, height: FH))
            if (e["kind"] as! String) == "scanlines" {
                c.setFillColor(CGColor(gray: 0, alpha: amt * 0.5)); var y = 0; while y < FH { c.fill(CGRect(x: 0, y: y, width: FW, height: 3)); y += 6 }
            } else {
                var r = LCG(s: 99); for _ in 0..<60000 { c.setFillColor(CGColor(gray: r.next() > 0.5 ? 1 : 0, alpha: amt * 0.12)); c.fill(CGRect(x: Int(r.next()*Double(FW)), y: Int(r.next()*Double(FH)), width: 2, height: 2)) }
            }
            img = c.makeImage()!
        default:
            var out = CIImage(cgImage: img)
            switch e["kind"] as! String {
            case "vignette": out = out.applyingFilter("CIVignette", parameters: ["inputIntensity": amt * 2, "inputRadius": 2.0])
            case "posterize": out = out.applyingFilter("CIColorPosterize", parameters: ["inputLevels": max(2, (e["levels"] as? NSNumber)?.doubleValue ?? 6)])
            case "bloom": out = out.applyingFilter("CIBloom", parameters: ["inputRadius": 20.0, "inputIntensity": amt]).cropped(to: CGRect(x: 0, y: 0, width: FW, height: FH))
            default: break
            }
            if let o = ci.createCGImage(out, from: CGRect(x: 0, y: 0, width: FW, height: FH)) { img = o }
        }
    }
    return img
}

// MARK: main
let args = CommandLine.arguments
guard args.count == 3 else { FileHandle.standardError.write(Data("usage: scene-render in.json out.png\n".utf8)); exit(2) }
let t0 = Date()
do {
    let sc = try validate(try Data(contentsOf: URL(fileURLWithPath: args[1])))
    let tv = Date().timeIntervalSince(t0)
    let img = try render(sc, start: t0)
    guard let dst = CGImageDestinationCreateWithURL(URL(fileURLWithPath: args[2]) as CFURL, UTType.png.identifier as CFString, 1, nil) else { throw Reject("png dest") }
    CGImageDestinationAddImage(dst, img, nil); guard CGImageDestinationFinalize(dst) else { throw Reject("png write") }
    if trace { print("TRACE " + traceMax.sorted { $0.key < $1.key }.map { String(format: "%@=%.0fms", $0.key, $0.value) }.joined(separator: " ")) }
    print(String(format: "OK nodes=%d validate=%.0fms total=%.0fms", sc.nodes.count, tv*1000, Date().timeIntervalSince(t0)*1000))
} catch { print("REJECT: \(error)"); exit(1) }
