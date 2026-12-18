// Compare two PNG files pixel by pixel after decoding to RGBA8.
// usage: compare a.png b.png
import Foundation
import CoreGraphics
import ImageIO

func rgba(_ path: String) -> (w: Int, h: Int, px: [UInt8])? {
    guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
    let w = img.width, h = img.height
    var px = [UInt8](repeating: 0, count: w * h * 4)
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                        space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
    return (w, h, px)
}

let a = CommandLine.arguments
guard a.count == 3, let x = rgba(a[1]), let y = rgba(a[2]) else { print("ERR decode"); exit(1) }
guard x.w == y.w, x.h == y.h else { print("ERR size"); exit(1) }
var maxD = 0, diffPx = 0, sum = 0
for i in stride(from: 0, to: x.px.count, by: 4) {
    var pixelDiff = false
    for c in 0..<4 {
        let d = abs(Int(x.px[i + c]) - Int(y.px[i + c]))
        if d > maxD { maxD = d }
        sum += d
        if d != 0 { pixelDiff = true }
    }
    if pixelDiff { diffPx += 1 }
}
let total = x.w * x.h
let mean = Double(sum) / Double(x.px.count)
print("maxChannelDiff=\(maxD) diffPixels=\(diffPx)/\(total) meanAbsDiff=\(String(format: "%.6f", mean))")
