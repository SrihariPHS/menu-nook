#if canImport(SQLite3)
import Foundation
import SQLite3
import Testing
@testable import NookCore

/// A made-up database with the tables Messages uses. No real one is opened.
struct MessagesFileTests {
    private func make(_ rows: String) throws -> URL {
        let file = FileManager.default.temporaryDirectory.appending(path: "nook-chat-\(UUID().uuidString).db")
        var db: OpaquePointer?
        #expect(sqlite3_open(file.path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }
        let sql = """
        CREATE TABLE chat(ROWID INTEGER PRIMARY KEY, guid TEXT, chat_identifier TEXT, display_name TEXT);
        CREATE TABLE handle(ROWID INTEGER PRIMARY KEY, id TEXT);
        CREATE TABLE chat_handle_join(chat_id INTEGER, handle_id INTEGER);
        CREATE TABLE message(ROWID INTEGER PRIMARY KEY, text TEXT, attributedBody BLOB, is_from_me INTEGER, is_read INTEGER, item_type INTEGER, cache_has_attachments INTEGER);
        CREATE TABLE chat_message_join(chat_id INTEGER, message_id INTEGER, message_date INTEGER);
        \(rows)
        """
        #expect(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
        return file
    }

    @Test func newestFirst() throws {
        let now = Int64(Date.now.timeIntervalSinceReferenceDate * 1e9), hour = Int64(3600 * 1e9)
        let archived = NSArchiver.archivedData(withRootObject: NSAttributedString(string: "See you at six 👋")).map { String(format: "%02x", $0) }.joined()
        let file = try make("""
        INSERT INTO chat VALUES (1,'iMessage;-;+61400000001','+61400000001',''), (2,'iMessage;+;chat9','chat9','Family'), (3,'iMessage;-;a@b.c','a@b.c',NULL), (4,'empty','empty','');
        INSERT INTO handle VALUES (1,'+61400000001'), (2,'a@b.c');
        INSERT INTO chat_handle_join VALUES (1,1), (2,1), (2,2), (3,2);
        INSERT INTO message VALUES (1,'old',NULL,0,1,0,0), (2,NULL,X'\(archived)',0,0,0,0), (3,'On my way',NULL,1,0,0,0), (4,char(65532),NULL,0,0,0,1), (5,'joined',NULL,0,0,1,0), (6,'first unread',NULL,0,0,0,0);
        INSERT INTO chat_message_join VALUES (1,1,\(now - 5 * hour)), (1,6,\(now - 4 * hour)), (1,2,\(now - hour)), (2,5,\(now - 3 * hour)), (2,3,\(now - 2 * hour)), (3,4,\(now - 100));
        """)
        defer { try? FileManager.default.removeItem(at: file) }
        let found = try MessagesFile.read(file)
        #expect(found.map(\.id) == ["iMessage;-;a@b.c", "iMessage;-;+61400000001", "iMessage;+;chat9"])
        #expect(found.map(\.last) == ["Attachment", "See you at six 👋", "On my way"])
        #expect(found.map(\.unread) == [1, 2, 0])
        #expect(found[2].name == "Family" && found[2].members.count == 2 && found[2].mine)
        #expect(abs(found[0].at.timeIntervalSinceNow) < 5)
        #expect(try MessagesFile.read(file, limit: 1).count == 1)
    }

    @Test func refusesWhatItCannotRead() {
        #expect(throws: MessagesFile.Unreadable.self) { try MessagesFile.read(URL(fileURLWithPath: "/nowhere/chat.db")) }
        #expect(throws: MessagesFile.Unreadable.self) { let file = FileManager.default.temporaryDirectory.appending(path: "nook-not-a-db-\(UUID().uuidString)"); try Data("hello, this is text, not a database".utf8).write(to: file); defer { try? FileManager.default.removeItem(at: file) }; _ = try MessagesFile.read(file) }
    }
}
#endif
