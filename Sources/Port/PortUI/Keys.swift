/// Which key is which: Windows' numbers, and the Mac's that Nook knows them by.
public enum Keys {
    static let mac: [Int: UInt16] = {
        var d: [Int: UInt16] = [0x08: 51, 0x09: 48, 0x0D: 36, 0x1B: 53, 0x20: 49, 0x21: 116, 0x22: 121, 0x23: 119, 0x24: 115, 0x25: 123, 0x26: 126, 0x27: 124, 0x28: 125, 0x2E: 117,
                                 0xBA: 41, 0xBB: 24, 0xBC: 43, 0xBD: 27, 0xBE: 47, 0xBF: 44, 0xC0: 50, 0xDB: 33, 0xDC: 42, 0xDD: 30, 0xDE: 39,
                                 0x6A: 67, 0x6B: 69, 0x6D: 78, 0x6E: 65, 0x6F: 75, 0x14: 57, 0x10: 56, 0xA0: 56, 0xA1: 60, 0x11: 55, 0xA2: 55, 0xA3: 54, 0x12: 58, 0xA4: 58, 0xA5: 61, 0x5B: 59, 0x5C: 62]
        for (c, k) in zip("ABCDEFGHIJKLMNOPQRSTUVWXYZ".utf8, [0, 11, 8, 2, 14, 3, 5, 4, 34, 38, 40, 37, 46, 45, 31, 35, 12, 15, 1, 17, 32, 9, 13, 7, 16, 6] as [UInt16]) { d[Int(c)] = k }
        for (i, k) in ([29, 18, 19, 20, 21, 23, 22, 26, 28, 25] as [UInt16]).enumerated() { d[0x30 + i] = k }
        for (i, k) in ([82, 83, 84, 85, 86, 87, 88, 89, 91, 92] as [UInt16]).enumerated() { d[0x60 + i] = k }
        for (i, k) in ([122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90] as [UInt16]).enumerated() { d[0x70 + i] = k }
        return d
    }()
    /// The Windows key for one of the Mac's.
    public static func windows(_ code: UInt32) -> Int? { let all = mac.filter { UInt32($0.value) == code }.keys; return all.max { a, b in a >= 0xA0 && a < 0xA6 ? true : a < b && !(b >= 0xA0 && b < 0xA6) } }
}
