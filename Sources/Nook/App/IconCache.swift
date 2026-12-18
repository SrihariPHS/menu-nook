import AppKit
import NookCore
import SwiftUI

enum IconCache {
    private static var cache: [String: NSImage] = [:]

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

/// The tile of a folder of apps, like iOS: the first few apps in a small grid on a frosted well
/// (2×2 up to four apps, 3×3 beyond).
struct FolderPreview<Cell: View>: View {
    let count: Int
    @ViewBuilder var cell: (Int) -> Cell

    var body: some View {
        let n = count > 4 ? 3 : 2
        GeometryReader { geo in
            let w = geo.size.width, pad = w * 0.1, gap = w * 0.06
            let size = (w - pad * 2 - gap * CGFloat(n - 1)) / CGFloat(n)
            Grid(horizontalSpacing: gap, verticalSpacing: gap) {
                ForEach(0..<n, id: \.self) { row in
                    GridRow {
                        ForEach(0..<n, id: \.self) { col in
                            let i = row * n + col
                            if i < count { cell(i).frame(width: size, height: size) } else { Color.clear.frame(width: size, height: size) }
                        }
                    }
                }
            }
            .padding(pad)
            .background(.primary.opacity(0.09), in: .rect(cornerRadius: w * 0.26, style: .continuous))
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

extension JSONEncoder {
    static var pretty: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }
}
