#if canImport(SQLite3)
import Foundation
import SQLite3

/// The newest conversations in Messages' own database, opened read only. The layout isn't documented
/// by Apple; if a macOS changes it, this fails as a whole and Nook says it can't read them.
public enum MessagesFile {
    public struct Unreadable: Error {}

    public static func read(_ file: URL, limit: Int = 14) throws -> [Conversation] {
        var db: OpaquePointer?
        guard sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else { sqlite3_close(db); throw Unreadable() }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 800)
        let sql = """
        SELECT c.guid, c.chat_identifier, c.display_name, m.text, m.attributedBody, m.is_from_me, l.d,
          (SELECT COUNT(*) FROM chat_message_join u JOIN message n ON n.ROWID = u.message_id
             WHERE u.chat_id = c.ROWID AND n.is_from_me = 0 AND n.is_read = 0 AND n.item_type = 0 AND u.message_date > ?1),
          (SELECT group_concat(h.id, char(10)) FROM chat_handle_join w JOIN handle h ON h.ROWID = w.handle_id WHERE w.chat_id = c.ROWID),
          m.cache_has_attachments
        FROM (SELECT chat_id, MAX(message_date) AS d FROM chat_message_join GROUP BY chat_id ORDER BY d DESC LIMIT ?2) l
        JOIN chat c ON c.ROWID = l.chat_id
        JOIN chat_message_join j ON j.chat_id = l.chat_id AND j.message_date = l.d
        JOIN message m ON m.ROWID = j.message_id
        GROUP BY c.ROWID ORDER BY l.d DESC
        """
        var query: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &query, nil) == SQLITE_OK else { throw Unreadable() }
        defer { sqlite3_finalize(query) }
        sqlite3_bind_int64(query, 1, Int64(Date.now.addingTimeInterval(-30 * 86_400).timeIntervalSinceReferenceDate * 1e9))
        sqlite3_bind_int(query, 2, Int32(limit))
        func text(_ i: Int32) -> String? { sqlite3_column_text(query, i).map { String(cString: $0) }.flatMap { $0.isEmpty ? nil : $0 } }
        var out: [Conversation] = []
        while true {
            let step = sqlite3_step(query)
            if step == SQLITE_DONE { break }
            guard step == SQLITE_ROW else { throw Unreadable() }
            guard let id = text(0) else { continue }
            var body = text(3)?.replacingOccurrences(of: "\u{fffc}", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            if body?.isEmpty != false, let blob = sqlite3_column_blob(query, 4) { body = MessageBody.text(Data(bytes: blob, count: Int(sqlite3_column_bytes(query, 4)))) }
            let members = text(8)?.split(separator: "\n").map(String.init) ?? [text(1)].compactMap { $0 }
            out.append(Conversation(id: id, name: text(2) ?? members.joined(separator: ", "), members: members,
                                    last: String((body?.isEmpty == false ? body! : sqlite3_column_int(query, 9) > 0 ? "Attachment" : "Message").prefix(400)),
                                    mine: sqlite3_column_int(query, 5) != 0, at: MessageBody.date(sqlite3_column_int64(query, 6)), unread: Int(sqlite3_column_int(query, 7))))
        }
        return out
    }
}
#endif
