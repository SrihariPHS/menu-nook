import CoreGraphics
import Testing
@testable import NookCore

struct HomeGridTests {
    private func t(_ id: String, _ row: Int, _ wide: Int, _ tall: Int) -> HomeGrid.Tile { .init(id, row: row, wide: wide, tall: tall) }
    private var home: [HomeGrid.Tile] { [t("sky", 0, 6, 6), t("timer", 0, 9, 6), t("next", 0, 7, 3), t("clips", 3, 7, 3)] }

    @Test func tilesSlideLeftAndNeverOverlap() {
        #expect(HomeGrid.place(home, rows: 6).map(\.column) == [0, 6, 15, 15])
        var ids = home
        for (i, size) in [(2, 2), (7, 2), (3, 6), (14, 9), (5, 4), (2, 5)].enumerated() { ids = HomeGrid.put(t("n\(i)", i, size.0, size.1), column: Double(i * 3), row: Double(i % 4), in: ids, rows: 6) }
        let rects = HomeGrid.place(ids, rows: 6).map(HomeGrid.rect)
        #expect(ids.count == 10)
        for (i, a) in rects.enumerated() { for b in rects[(i + 1)...] { #expect(!a.insetBy(dx: 0.1, dy: 0.1).intersects(b)) } }
        #expect(rects.allSatisfy { $0.minY >= 0 && $0.maxY <= HomeGrid.length(6) + 0.1 })
    }

    @Test func aTileGoesWhereItIsDropped() {
        // The date, dropped between the timer and the small ones.
        #expect(HomeGrid.put(home[0], column: 9, row: 0, in: home, rows: 6).map(\.id) == ["timer", "sky", "next", "clips"])
        // The lower small one, dropped above the other.
        let up = HomeGrid.put(home[3], column: 15, row: -0.4, in: home, rows: 6)
        #expect(up.first { $0.id == "clips" }?.row == 0)
        // Barely moved, it stays.
        #expect(HomeGrid.put(home[1], column: 6.4, row: 0.2, in: home, rows: 6) == home)
    }

    @Test func aNewTileFillsAHoleFirst() {
        let tiles = [t("sky", 0, 6, 6), t("music", 0, 7, 2)]
        let new = HomeGrid.add(t("stats", 0, 6, 2), to: tiles, rows: 6)
        #expect(HomeGrid.width(new, rows: 6) == 13 && new.last?.row == 2)
        #expect(HomeGrid.add(t("book", 0, 5, 6), to: tiles, rows: 6).last?.row == 0)
    }

    @Test func survivesBadTextAndOtherHeights() {
        #expect(HomeGrid.tiles(HomeGrid.text(home)) == home)
        #expect(HomeGrid.tiles("sky:1.2,x,book:a.b.c,next:0.7.3,next:0.2.2") == [t("next", 0, 7, 3)])
        #expect(HomeGrid.place(home, rows: 3).allSatisfy { $0.tile.row + $0.tile.tall <= 3 })
        #expect(HomeGrid.place([t("a", 99, 99, 99)], rows: 4) == [.init(tile: t("a", 0, 14, 4), column: 0)])
    }

    @Test func homeFromBeforeLooksTheSame() {
        let usual = ["sky": t("sky", 0, 6, 6), "timer": t("timer", 0, 9, 6), "next": t("next", 0, 7, 3), "clips": t("clips", 0, 7, 3), "music": t("music", 0, 7, 2)]
        #expect(HomeGrid.carried(["sky", "timer", "next", "clips"], widths: [:], rows: 6) { usual[$0] } == home)
        let more = HomeGrid.carried(["music", "next", "gone", "sky"], widths: ["music": 246, "sky": 246], rows: 6) { usual[$0] }
        #expect(more == [t("music", 0, 8, 2), t("next", 2, 8, 4), t("sky", 0, 8, 6)])
    }
}
