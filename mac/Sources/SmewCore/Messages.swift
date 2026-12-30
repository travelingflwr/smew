#if os(macOS)
import Foundation
import SQLite3

/// Reads what Messages keeps on this Mac. It's opened to read only, each time.
public enum Messages {
    static let folder = NSHomeDirectory() + "/Library/Messages"

    public static func chats(since: Date) -> [Chat]? { chats(since: since, file: folder + "/chat.db") }

    static func chats(since: Date, file: String, each: Int = 40) -> [Chat]? {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(file, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return nil }
        sqlite3_busy_timeout(db, 2000)
        func rows<T>(_ sql: String, _ values: [Int64], _ row: (OpaquePointer) -> T?) -> [T]? {
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return nil }
            for (i, value) in values.enumerated() { sqlite3_bind_int64(statement, Int32(i + 1), value) }
            var out: [T] = []
            while true {
                switch sqlite3_step(statement) {
                case SQLITE_ROW: if let one = row(statement) { out.append(one) }
                case SQLITE_DONE: return out
                default: return nil
                }
            }
        }
        func text(_ row: OpaquePointer, _ i: Int32) -> String { sqlite3_column_text(row, i).map { String(cString: $0) } ?? "" }

        let from = Int64(max(0, min(since.timeIntervalSinceReferenceDate, 9e9)) * 1e9)
        // What Messages put aside, for whatever reason, is told as from a stranger, not hidden.
        guard let found = rows("""
            select c.ROWID, c.guid, ifnull(c.display_name, ''), c.is_filtered from chat c
            join chat_message_join j on j.chat_id = c.ROWID join message m on m.ROWID = j.message_id
            where m.date > ? and m.item_type = 0 and m.associated_message_type = 0 and ifnull(c.is_blackholed, 0) = 0
            group by c.ROWID order by max(m.date) desc limit 60
            """, [from], { (sqlite3_column_int64($0, 0), text($0, 1), text($0, 2), sqlite3_column_int($0, 3)) }) else { return nil }
        return found.compactMap { id, guid, name, filtered in
            let people = rows("select h.id from chat_handle_join j join handle h on h.ROWID = j.handle_id where j.chat_id = ? order by h.id", [id]) { text($0, 0) } ?? []
            let messages = rows("""
                select m.text, m.attributedBody, m.date, m.is_from_me, m.is_read, m.cache_has_attachments, h.id from message m
                join chat_message_join j on j.message_id = m.ROWID left join handle h on h.ROWID = m.handle_id
                where j.chat_id = ? and m.item_type = 0 and m.associated_message_type = 0 and ifnull(m.date_retracted, 0) = 0
                order by m.date desc limit \(each)
                """, [id]) { row -> Chat.Message? in
                var said = text(row, 0)
                if said.isEmpty, let bytes = sqlite3_column_blob(row, 1) { said = body(Data(bytes: bytes, count: Int(sqlite3_column_bytes(row, 1)))) ?? "" }
                said = said.replacingOccurrences(of: "\u{FFFC}", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
                if sqlite3_column_int(row, 5) != 0 { said = said.isEmpty ? "(a picture or a file)" : said + " (with a picture or a file)" }
                if said.isEmpty { return nil }
                let mine = sqlite3_column_int(row, 3) != 0
                return Chat.Message(from: mine ? nil : text(row, 6), at: Date(timeIntervalSinceReferenceDate: Double(sqlite3_column_int64(row, 2)) / 1e9), text: said, read: mine || sqlite3_column_int(row, 4) != 0)
            }
            guard let messages, !messages.isEmpty, !people.isEmpty else { return nil }
            return Chat(id: Int(id), guid: guid, name: name, people: people, messages: messages.reversed(), stranger: filtered != 0)
        }
    }

    /// The words in an attributed string as Messages stores one: after the name of its
    /// class comes a "+", then how long it is, then the text.
    static func body(_ data: Data) -> String? {
        let bytes = [UInt8](data)
        guard let name = data.range(of: Data("NSString".utf8)) ?? data.range(of: Data("NSMutableString".utf8)) else { return nil }
        var at = data.distance(from: data.startIndex, to: name.upperBound)
        guard let plus = bytes[at..<min(at + 12, bytes.count)].firstIndex(of: 0x2B) else { return nil }
        at = plus + 1
        guard at < bytes.count else { return nil }
        var length = Int(bytes[at])
        at += 1
        let wide = length == 0x81 ? 2 : length == 0x82 ? 4 : 0
        if wide > 0 {
            guard at + wide <= bytes.count else { return nil }
            length = (0..<wide).reduce(0) { $0 | Int(bytes[at + $1]) << (8 * $1) }
            at += wide
        } else if length >= 0x80 { return nil }
        guard length >= 0, at + length <= bytes.count else { return nil }
        return String(bytes: bytes[at..<at + length], encoding: .utf8)
    }
}

/// Says when Messages wrote something down.
@MainActor final class TextWatch {
    private let changed: () -> Void
    private var source: DispatchSourceFileSystemObject?
    private var soon: Task<Void, Never>?
    private var stopped = false

    init(_ changed: @escaping () -> Void) {
        self.changed = changed
        follow()
    }
    private func follow() {
        if stopped { return }
        let file = Darwin.open(Messages.folder + "/chat.db-wal", O_EVTONLY)
        if file < 0 { return again() }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: file, eventMask: [.write, .extend, .delete, .rename], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                if !source.data.intersection([.delete, .rename]).isEmpty { source.cancel(); self.source = nil; self.again() }
                // It writes a few times for each message.
                if self.soon == nil {
                    self.soon = Task { try? await Task.sleep(for: .seconds(1)); self.soon = nil; if !self.stopped { self.changed() } }
                }
            }
        }
        source.setCancelHandler { Darwin.close(file) }
        source.resume()
        self.source = source
    }
    private func again() { Task { [weak self] in try? await Task.sleep(for: .seconds(30)); self?.follow() } }
    func stop() { stopped = true; source?.cancel(); source = nil }
}
#endif
