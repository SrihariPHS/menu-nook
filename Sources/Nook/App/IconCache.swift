import AppKit
import NookCore
import SwiftUI

enum IconCache {
    private static var cache: [String: NSImage] = [:]

    /// Pictures are only worth keeping while something shows them.
    static func rest() {
        cache = [:]
        AppArt.rest()
        Brand.rest()
        AppIcon.rest()
        SkyPaintView.rest()
    }

    static func app(_ path: String) -> NSImage {
        if let hit = cache[path] { return hit }
        let icon = NSWorkspace.shared.icon(forFile: path)
        cache[path] = icon
        return icon
    }

    static func file(_ path: String) -> NSImage? {
        if let hit = cache["file:" + path] { return hit }
        guard let image = NSImage(contentsOfFile: path) else { return nil }
        cache["file:" + path] = image
        return image
    }
}

extension JSONEncoder {
    static var pretty: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }
}
