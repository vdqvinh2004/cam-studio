// Vietnamese diacritic glyph check for the fonts the renderer names.
import Foundation
import CoreText

let sample = "Đèn Mini: ấm áp, Giá rẻ, Ưu điểm, Nhược điểm, ệ ồ ữ ơ ư đ Đ ắ ộ ự ỳ ỵ"
let scalars = Array(sample.unicodeScalars)
for name in ["HelveticaNeue", "HelveticaNeue-Bold"] {
    let font = CTFontCreateWithName(name as CFString, 40, nil)
    print("font \(name) postscript=\(CTFontCopyPostScriptName(font) as String)")
    var missing: [String] = []
    for s in scalars where s.value > 127 {
        var chars = Array(String(s).utf16)
        var glyphs = [CGGlyph](repeating: 0, count: chars.count)
        let ok = CTFontGetGlyphsForCharacters(font, &chars, &glyphs, chars.count)
        if !ok || glyphs.contains(0) {
            let fb = CTFontCreateForString(font, String(s) as CFString, CFRange(location: 0, length: chars.count))
            missing.append("U+\(String(s.value, radix: 16, uppercase: true)) fallback=\(CTFontCopyPostScriptName(fb) as String)")
        }
    }
    let nonAscii = scalars.filter { $0.value > 127 }.count
    print("  nonASCII=\(nonAscii) directGlyphMissing=\(missing.count)")
    for m in missing { print("  \(m)") }
    // Whole-string fallback: which font CoreText picks for the full sentence.
    let whole = CTFontCreateForString(font, sample as CFString, CFRange(location: 0, length: sample.utf16.count))
    print("  wholeStringFont=\(CTFontCopyPostScriptName(whole) as String)")
}
