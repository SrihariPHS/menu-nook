// Writes how wide each letter is on a Mac, so lines on Windows break, and stand, where they do here.
//   swift scripts/windows/widths.swift > Sources/Port/PortUI/WidthData.swift
import CoreText
import Foundation

func font(_ size: CGFloat, _ weight: Int, _ design: String, _ wide: Bool, digits: Bool = false) -> CTFont {
    let w: CGFloat = [200: -0.6, 300: -0.4, 400: 0, 500: 0.23, 600: 0.3, 700: 0.4, 800: 0.56][weight]!
    var t: [CFString: Any] = [kCTFontWeightTrait: w]
    if design != "d" { t["NSCTFontUIFontDesignTrait" as CFString] = ["r": "NSCTFontUIFontDesignRounded", "s": "NSCTFontUIFontDesignSerif", "m": "NSCTFontUIFontDesignMonospaced"][design]! }
    if wide { t[kCTFontWidthTrait] = 0.2 }
    var a: [CFString: Any] = [kCTFontTraitsAttribute: t]
    if digits { a[kCTFontFeatureSettingsAttribute] = [[kCTFontFeatureTypeIdentifierKey: 6, kCTFontFeatureSelectorIdentifierKey: 0]] }
    let base = CTFontCreateUIFontForLanguage(.system, size, nil)!
    return CTFontCreateWithFontDescriptor(CTFontDescriptorCreateCopyWithAttributes(CTFontCopyFontDescriptor(base), a as CFDictionary), size, nil)
}
func width(_ s: String, _ f: CTFont) -> CGFloat { CGFloat(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.init(kCTFontAttributeName as String): f])), nil, nil, nil)) }
func pack(_ v: Int) -> String { let v = max(0, min(8099, v)); func c(_ x: Int) -> Character { x == 57 ? "!" : Character(Unicode.Scalar(UInt8(35 + x))) }; return "\(c(v / 90))\(c(v % 90))" }

let more = "‐‑–—‘’‚“”„†‡•…‰′″‹›⁄€™−×÷≈≠≤≥½⅓⅔¼¾⅛←↑→↓↔↵⇧⇥⌃⌘⌥⌫⎋⏎▲▶▼◀●○✓✕✗★☆ΔΩαβγδμπσω\u{2009}\u{202F}\u{2007}"
var letters = (0x20...0x7E).map { Unicode.Scalar($0)! } + (0xA0...0x17F).map { Unicode.Scalar($0)! }.filter { $0.value != 0xAD } + more.unicodeScalars
let sizes: [CGFloat] = [9, 11, 13, 15, 17, 20, 24, 28, 44, 80]
let kinds: [(String, [Int], Bool)] = [("d", [200, 300, 400, 500, 600, 700, 800], false), ("d", [400, 500, 600, 700], true), ("r", [400, 500, 600, 700], false), ("s", [400, 500, 600, 700], false), ("m", [400, 500, 600, 700], false)]

print("// Made by scripts/windows/widths.swift. How wide letters are on a Mac, in thousandths of their size.\n#if !canImport(Darwin)")
print("let widthLetters: [UInt32] = [\(letters.map { String($0.value) }.joined(separator: ","))]")
print("let widthSizes: [Double] = [\(sizes.map { "\($0)" }.joined(separator: ","))]")
print("let widthData = #\"\"\"")
for (d, weights, wide) in kinds { for w in weights { for s in sizes {
    let f = font(s, w, d, wide), n = font(s, w, d, wide, digits: true)
    // The last is a figure when figures all take the same room.
    print("\(d)\(wide ? "w" : "")\(w)|" + letters.map { pack(Int((width(String($0), f) / s * 1000).rounded())) }.joined() + pack(Int((width("0", n) / s * 1000).rounded())))
} } }
print("\"\"\"#")
// Letters that stand closer or further apart next to each other: at reading size, and large.
let near = (0x20...0x7E).map { Character(Unicode.Scalar($0)!) } + Array("‘’“”–—…")
for (name, s) in [("widthPairs", 13.0), ("widthPairsLarge", 28.0)] as [(String, CGFloat)] {
    let f = font(s, 600, "d", false), one = Dictionary(uniqueKeysWithValues: near.map { ($0, width(String($0), f)) })
    var out = ""
    for a in near { for b in near { let k = Int(((width("\(a)\(b)", f) - one[a]! - one[b]!) / s * 1000).rounded()); if abs(k) > 5 { out += "\(a)\(b)" + pack(k + 1000) } } }
    print("let \(name) = ##\"\"\"\n\(out)\n\"\"\"##")
}
print("#endif")
