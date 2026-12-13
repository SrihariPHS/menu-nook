import Testing
@testable import NookCore

struct FolderGridTests {
    @Test func rowsBalanceWithoutASingleStrandedTile() {
        #expect(FolderGrid.columns(count: 0, limit: 8) == 1)
        #expect(FolderGrid.columns(count: 8, limit: 8) == 8)
        #expect(FolderGrid.columns(count: 9, limit: 8) == 5)
        #expect(FolderGrid.columns(count: 13, limit: 8) == 7)
        #expect(FolderGrid.columns(count: 13, limit: 3) == 3)
        #expect(FolderGrid.column(of: 7, count: 13, columns: 7) == 0.5)
        #expect(FolderGrid.column(of: 12, count: 13, columns: 7) == 5.5)
        #expect(FolderGrid.column(of: 1, count: 3, columns: 7) == 3)
    }

    @Test func arrowsReachEveryTileAndChooseNearestCentredRow() {
        #expect(FolderGrid.next(from: nil, direction: .right, count: 0, columns: 3) == nil)
        #expect(FolderGrid.next(from: nil, direction: .right, count: 5, columns: 3) == 0)
        #expect(FolderGrid.next(from: 4, direction: .right, count: 5, columns: 3) == 0)
        #expect(FolderGrid.next(from: 0, direction: .left, count: 5, columns: 3) == 4)
        #expect(FolderGrid.next(from: 5, direction: .down, count: 7, columns: 3) == 6)
        #expect(FolderGrid.next(from: 6, direction: .up, count: 7, columns: 3) == 4)
        #expect(FolderGrid.next(from: 0, direction: .up, count: 7, columns: 3) == 0)
    }
}
