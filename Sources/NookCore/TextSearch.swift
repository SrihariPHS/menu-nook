import Foundation

/// Finds the same words `localizedCaseInsensitiveContains` does. Nearly all text is plain, and there it compares bytes, many at
/// once; anything it can't be sure of goes to the system's search.
public struct TextSearch: Sendable {
    private let typed: String
    /// What to look for in small letters, when it is plain.
    private let low: [UInt8]?

    public init(_ typed: String) {
        self.typed = typed
        // Turkish, Azeri and Lithuanian have rules of their own for a plain i.
        let own = ["tr", "az", "lt"].contains(Locale.current.language.languageCode?.identifier ?? "")
        low = !own && !typed.isEmpty && typed.utf8.allSatisfy { $0 >= 32 && $0 < 127 } ? typed.utf8.map(Self.small) : nil
    }

    public func finds(in text: String) -> Bool {
        guard let low else { return text.localizedCaseInsensitiveContains(typed) }
        var text = text
        return text.withUTF8 { Self.isPlain($0) ? Self.holds($0, low) : nil } ?? text.localizedCaseInsensitiveContains(typed)
    }

    private static func small(_ b: UInt8) -> UInt8 { b >= 65 && b <= 90 ? b + 32 : b }

    /// Only ASCII, dashes and curly quotes (U+2010 to U+2027, U+202F), and accented Latin letters. None of them is another
    /// way to write a plain letter, or changes the one before it. ß is left out: it is found by "ss".
    private static func isPlain(_ text: UnsafeBufferPointer<UInt8>) -> Bool {
        var i = 0
        let end = text.count, bytes = UnsafeRawBufferPointer(text)
        while i < end {
            if i + 32 <= end, bytes.loadUnaligned(fromByteOffset: i, as: SIMD4<UInt64>.self) & SIMD4(repeating: 0x8080_8080_8080_8080) == .zero { i += 32; continue }
            let b = text[i]
            if b < 128 { i += 1 }
            else if b == 0xE2, i + 2 < end, text[i + 1] == 0x80, (0x90...0xA7).contains(text[i + 2]) || text[i + 2] == 0xAF { i += 3 }
            else if b == 0xC3, i + 1 < end, text[i + 1] != 0x9F { i += 2 }
            else { return false }
        }
        return true
    }

    /// Looks where both the first and the last letter fit, 32 places at a time.
    private static func holds(_ text: UnsafeBufferPointer<UInt8>, _ low: [UInt8]) -> Bool {
        let far = low.count - 1, end = text.count - far, bytes = UnsafeRawBufferPointer(text)
        guard end > 0 else { return false }
        func either(_ b: UInt8) -> (SIMD32<UInt8>, SIMD32<UInt8>) { (.init(repeating: b), .init(repeating: b >= 97 && b <= 122 ? b - 32 : b)) }
        let (first, First) = either(low[0]), (last, Last) = either(low[far])
        func here(_ i: Int) -> Bool { low.indices.allSatisfy { small(text[i + $0]) == low[$0] } }
        var i = 0
        while i + 32 <= end {
            let a = bytes.loadUnaligned(fromByteOffset: i, as: SIMD32<UInt8>.self), b = bytes.loadUnaligned(fromByteOffset: i + far, as: SIMD32<UInt8>.self)
            let fits = ((a .== first) .| (a .== First)) .& ((b .== last) .| (b .== Last))
            if any(fits) { for k in 0..<32 where fits[k] && here(i + k) { return true } }
            i += 32
        }
        return (i..<end).contains(where: here)
    }
}
