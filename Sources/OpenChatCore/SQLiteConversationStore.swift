import Foundation
import SQLite3
import OpenChatModels

/// Stores conversations and projects in one SQLite database using the system `SQLite3` library.
///
/// Each row keeps the full conversation as JSON for lossless round-tripping, next to indexed
/// columns for sorting and background-run lookups. Titles and message text are indexed with FTS5,
/// so search ignores case and accents. On-disk databases use WAL mode. Every write runs in one
/// `BEGIN IMMEDIATE` transaction and rolls back on failure.
///
/// Incognito conversations are never written, and are never returned even if one was.
public actor SQLiteConversationStore: ConversationStore {
    /// Schema version stored in `PRAGMA user_version`.
    static let schemaVersion: Int32 = 1

    private let connection: SQLiteConnection
    private let log = OpenChatLog(category: "SQLiteConversationStore")
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    /// Opens or creates the database at `url`, creating its directory if needed.
    public init(url: URL) throws {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        } catch {
            throw ChatError(.storageFailed, diagnostic: "Couldn't create \(url.deletingLastPathComponent().path): \(error)")
        }
        try self.init(path: url.path, onDisk: true)
    }

    private init(path: String, onDisk: Bool) throws {
        let connection = try SQLiteConnection(path: path)
        try Self.configure(connection, onDisk: onDisk)
        try Self.migrate(connection)
        self.connection = connection
    }

    /// A private database that lives only as long as the store. Useful for tests and previews.
    public static func inMemory() throws -> SQLiteConversationStore {
        try SQLiteConversationStore(path: ":memory:", onDisk: false)
    }

    /// `Application Support/OpenChatUI/chat.sqlite`.
    public static func defaultURL() throws -> URL {
        do {
            let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            return base.appending(path: "OpenChatUI", directoryHint: .isDirectory).appending(path: "chat.sqlite")
        } catch {
            throw ChatError(.storageFailed, diagnostic: "Application Support unavailable: \(error)")
        }
    }

    // MARK: - Setup

    private static func configure(_ connection: SQLiteConnection, onDisk: Bool) throws {
        if onDisk {
            try connection.execute("PRAGMA journal_mode = WAL")
        }
        try connection.execute("PRAGMA busy_timeout = 5000")
        try connection.execute("PRAGMA foreign_keys = ON")
    }

    private static func migrate(_ connection: SQLiteConnection) throws {
        let version = try connection.userVersion()
        guard version <= schemaVersion else {
            throw ChatError(.storageFailed, diagnostic: "Database schema \(version) is newer than supported schema \(schemaVersion)")
        }
        if version < 1 {
            try connection.transaction {
                try connection.execute("""
                    CREATE TABLE IF NOT EXISTS projects (
                        id TEXT PRIMARY KEY NOT NULL,
                        sort_order INTEGER NOT NULL,
                        name TEXT NOT NULL,
                        is_pinned INTEGER NOT NULL DEFAULT 0,
                        is_archived INTEGER NOT NULL DEFAULT 0,
                        created_at REAL NOT NULL,
                        updated_at REAL NOT NULL,
                        payload_json BLOB NOT NULL
                    );
                    CREATE TABLE IF NOT EXISTS conversations (
                        id TEXT PRIMARY KEY NOT NULL,
                        project_id TEXT,
                        title TEXT NOT NULL,
                        is_pinned INTEGER NOT NULL DEFAULT 0,
                        is_unread INTEGER NOT NULL DEFAULT 0,
                        active_run_id TEXT,
                        last_event_sequence INTEGER,
                        created_at REAL NOT NULL,
                        updated_at REAL NOT NULL,
                        payload_json BLOB NOT NULL
                    );
                    CREATE INDEX IF NOT EXISTS conversations_updated_at ON conversations (updated_at DESC);
                    CREATE INDEX IF NOT EXISTS conversations_project_id ON conversations (project_id);
                    CREATE INDEX IF NOT EXISTS conversations_pinned_unread ON conversations (is_pinned, is_unread);
                    CREATE INDEX IF NOT EXISTS conversations_active_run_id ON conversations (active_run_id) WHERE active_run_id IS NOT NULL;
                    CREATE VIRTUAL TABLE IF NOT EXISTS conversations_fts USING fts5(
                        title,
                        body,
                        tokenize = 'unicode61 remove_diacritics 2'
                    );
                    PRAGMA user_version = 1;
                    """)
            }
        }
    }

    // MARK: - Conversations

    public func loadConversations() async throws -> [ChatConversation] {
        let statement = try connection.prepare("SELECT id, payload_json FROM conversations ORDER BY updated_at DESC")
        var conversations: [ChatConversation] = []
        while try statement.step() {
            if let conversation = decodeConversation(statement) {
                conversations.append(conversation)
            }
        }
        return conversations
    }

    public func loadConversation(id: UUID) async throws -> ChatConversation? {
        let statement = try connection.prepare("SELECT id, payload_json FROM conversations WHERE id = ?")
        try statement.bind(id.uuidString, at: 1)
        guard try statement.step() else { return nil }
        return decodeConversation(statement)
    }

    public func searchConversations(query: String) async throws -> [ChatConversation] {
        guard let match = Self.ftsQuery(for: query) else { return [] }
        let statement = try connection.prepare("""
            SELECT c.id, c.payload_json
            FROM conversations_fts
            JOIN conversations AS c ON c.rowid = conversations_fts.rowid
            WHERE conversations_fts MATCH ?
            ORDER BY c.updated_at DESC
            """)
        try statement.bind(match, at: 1)
        var conversations: [ChatConversation] = []
        while try statement.step() {
            if let conversation = decodeConversation(statement) {
                conversations.append(conversation)
            }
        }
        return conversations
    }

    public func save(_ conversation: ChatConversation) async throws {
        guard !conversation.isIncognito else { return }
        let payload: Data
        do {
            payload = try encoder.encode(conversation)
        } catch {
            throw ChatError(.storageFailed, diagnostic: "Couldn't encode conversation \(conversation.id): \(error)")
        }
        let body = Self.searchableText(of: conversation)
        try connection.transaction {
            let upsert = try connection.prepare("""
                INSERT INTO conversations (
                    id, project_id, title, is_pinned, is_unread, active_run_id, last_event_sequence,
                    created_at, updated_at, payload_json
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT (id) DO UPDATE SET
                    project_id = excluded.project_id,
                    title = excluded.title,
                    is_pinned = excluded.is_pinned,
                    is_unread = excluded.is_unread,
                    active_run_id = excluded.active_run_id,
                    last_event_sequence = excluded.last_event_sequence,
                    created_at = excluded.created_at,
                    updated_at = excluded.updated_at,
                    payload_json = excluded.payload_json
                """)
            try upsert.bind(conversation.id.uuidString, at: 1)
            try upsert.bind(conversation.projectID?.uuidString, at: 2)
            try upsert.bind(conversation.title, at: 3)
            try upsert.bind(conversation.isPinned, at: 4)
            try upsert.bind(conversation.isUnread, at: 5)
            try upsert.bind(conversation.activeRunID, at: 6)
            try upsert.bind(conversation.lastEventSequence, at: 7)
            try upsert.bind(conversation.createdAt.timeIntervalSince1970, at: 8)
            try upsert.bind(conversation.updatedAt.timeIntervalSince1970, at: 9)
            try upsert.bind(payload, at: 10)
            try upsert.run()

            // The upsert keeps the row's rowid stable, so the FTS row shares it.
            guard let rowID = try rowID(of: conversation.id) else {
                throw ChatError(.storageFailed, diagnostic: "Conversation row missing after upsert")
            }
            let deleteIndex = try connection.prepare("DELETE FROM conversations_fts WHERE rowid = ?")
            try deleteIndex.bind(rowID, at: 1)
            try deleteIndex.run()
            let insertIndex = try connection.prepare("INSERT INTO conversations_fts (rowid, title, body) VALUES (?, ?, ?)")
            try insertIndex.bind(rowID, at: 1)
            try insertIndex.bind(conversation.title, at: 2)
            try insertIndex.bind(body, at: 3)
            try insertIndex.run()
        }
    }

    public func deleteConversation(id: UUID) async throws {
        try connection.transaction {
            guard let rowID = try rowID(of: id) else { return }
            let deleteIndex = try connection.prepare("DELETE FROM conversations_fts WHERE rowid = ?")
            try deleteIndex.bind(rowID, at: 1)
            try deleteIndex.run()
            let deleteRow = try connection.prepare("DELETE FROM conversations WHERE rowid = ?")
            try deleteRow.bind(rowID, at: 1)
            try deleteRow.run()
        }
    }

    // MARK: - Projects

    public func loadProjects() async throws -> [ChatProject] {
        let statement = try connection.prepare("SELECT id, payload_json FROM projects ORDER BY sort_order")
        var projects: [ChatProject] = []
        while try statement.step() {
            do {
                projects.append(try decoder.decode(ChatProject.self, from: statement.data(at: 1)))
            } catch {
                log.error("Skipping unreadable project \(statement.string(at: 0) ?? "?"): \(error)")
            }
        }
        return projects
    }

    public func saveProjects(_ projects: [ChatProject]) async throws {
        let payloads: [Data]
        do {
            payloads = try projects.map { try encoder.encode($0) }
        } catch {
            throw ChatError(.storageFailed, diagnostic: "Couldn't encode projects: \(error)")
        }
        try connection.transaction {
            try connection.execute("DELETE FROM projects")
            let insert = try connection.prepare("""
                INSERT OR REPLACE INTO projects (id, sort_order, name, is_pinned, is_archived, created_at, updated_at, payload_json)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                """)
            for (offset, project) in projects.enumerated() {
                try insert.reset()
                try insert.bind(project.id.uuidString, at: 1)
                try insert.bind(offset, at: 2)
                try insert.bind(project.name, at: 3)
                try insert.bind(project.isPinned, at: 4)
                try insert.bind(project.isArchived, at: 5)
                try insert.bind(project.createdAt.timeIntervalSince1970, at: 6)
                try insert.bind(project.updatedAt.timeIntervalSince1970, at: 7)
                try insert.bind(payloads[offset], at: 8)
                try insert.run()
            }
        }
    }

    // MARK: - Helpers

    private func rowID(of id: UUID) throws -> Int? {
        let statement = try connection.prepare("SELECT rowid FROM conversations WHERE id = ?")
        try statement.bind(id.uuidString, at: 1)
        guard try statement.step() else { return nil }
        return statement.int(at: 0)
    }

    /// Decodes column 1 of a `SELECT id, payload_json` row. Unreadable and Incognito rows are skipped.
    private func decodeConversation(_ statement: SQLiteStatement) -> ChatConversation? {
        do {
            let conversation = try decoder.decode(ChatConversation.self, from: statement.data(at: 1))
            return conversation.isIncognito ? nil : conversation
        } catch {
            log.error("Skipping unreadable conversation \(statement.string(at: 0) ?? "?"): \(error)")
            return nil
        }
    }

    /// Title is indexed separately; the body holds every user and assistant message.
    static func searchableText(of conversation: ChatConversation) -> String {
        conversation.messages
            .filter { $0.role == .user || $0.role == .assistant }
            .map(\.text)
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    /// Turns free text into an FTS5 query that can never be a syntax error: every word becomes a
    /// quoted prefix term, so quotes, punctuation, and operators such as `OR`, `NEAR`, `*`, `^`, or
    /// `title:` are matched as plain text. Returns `nil` when nothing searchable is left.
    static func ftsQuery(for text: String) -> String? {
        let terms = text
            .split(whereSeparator: { $0.isWhitespace || $0.isNewline })
            .filter { word in word.contains { $0.isLetter || $0.isNumber } }
            .map { word in "\"" + word.replacingOccurrences(of: "\"", with: "\"\"") + "\"*" }
        return terms.isEmpty ? nil : terms.joined(separator: " ")
    }
}

// MARK: - SQLite wrapper

/// Owns one database handle. Used only from `SQLiteConversationStore`'s actor, which serializes access.
final class SQLiteConnection: @unchecked Sendable {
    let handle: OpaquePointer

    init(path: String) throws {
        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let code = sqlite3_open_v2(path, &db, flags, nil)
        guard code == SQLITE_OK, let db else {
            let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? "no handle"
            if let db { sqlite3_close_v2(db) }
            throw ChatError(.storageFailed, diagnostic: "SQLite open failed (\(code)): \(message)")
        }
        handle = db
    }

    deinit {
        sqlite3_close_v2(handle)
    }

    func error(_ code: Int32, _ context: String) -> ChatError {
        ChatError(.storageFailed, diagnostic: "SQLite \(context) failed (\(code)): \(String(cString: sqlite3_errmsg(handle)))")
    }

    /// Runs one or more statements that return no rows the caller needs.
    func execute(_ sql: String) throws {
        var message: UnsafeMutablePointer<CChar>?
        let code = sqlite3_exec(handle, sql, nil, nil, &message)
        guard code == SQLITE_OK else {
            let detail = message.map { String(cString: $0) } ?? ""
            sqlite3_free(message)
            throw ChatError(.storageFailed, diagnostic: "SQLite exec failed (\(code)): \(detail)")
        }
    }

    func prepare(_ sql: String) throws -> SQLiteStatement {
        var statement: OpaquePointer?
        let code = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
        guard code == SQLITE_OK, let statement else {
            throw error(code, "prepare")
        }
        return SQLiteStatement(statement, connection: self)
    }

    func userVersion() throws -> Int32 {
        let statement = try prepare("PRAGMA user_version")
        guard try statement.step() else { return 0 }
        return Int32(statement.int(at: 0) ?? 0)
    }

    /// Runs `body` inside `BEGIN IMMEDIATE ... COMMIT`, rolling back if anything throws.
    func transaction<T>(_ body: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE")
        do {
            let result = try body()
            try execute("COMMIT")
            return result
        } catch {
            // A failed COMMIT may already have rolled back; the original error is what matters.
            try? execute("ROLLBACK")
            throw error
        }
    }
}

/// A prepared statement, finalized when released.
final class SQLiteStatement {
    private let handle: OpaquePointer
    private let connection: SQLiteConnection

    /// `SQLITE_TRANSIENT`: SQLite copies bound values before the call returns.
    private static var transient: sqlite3_destructor_type {
        unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    }

    init(_ handle: OpaquePointer, connection: SQLiteConnection) {
        self.handle = handle
        self.connection = connection
    }

    deinit {
        sqlite3_finalize(handle)
    }

    func bind(_ value: String?, at index: Int32) throws {
        let code: Int32
        if let value {
            code = sqlite3_bind_text(handle, index, value, -1, Self.transient)
        } else {
            code = sqlite3_bind_null(handle, index)
        }
        try check(code, "bind text")
    }

    func bind(_ value: Int?, at index: Int32) throws {
        let code: Int32
        if let value {
            code = sqlite3_bind_int64(handle, index, Int64(value))
        } else {
            code = sqlite3_bind_null(handle, index)
        }
        try check(code, "bind integer")
    }

    func bind(_ value: Bool, at index: Int32) throws {
        try check(sqlite3_bind_int64(handle, index, value ? 1 : 0), "bind bool")
    }

    func bind(_ value: Double, at index: Int32) throws {
        try check(sqlite3_bind_double(handle, index, value), "bind double")
    }

    func bind(_ value: Data, at index: Int32) throws {
        let code = value.withUnsafeBytes { buffer in
            sqlite3_bind_blob(handle, index, buffer.baseAddress, Int32(buffer.count), Self.transient)
        }
        try check(code, "bind blob")
    }

    /// Advances to the next row. Returns `false` when there are no more rows.
    func step() throws -> Bool {
        let code = sqlite3_step(handle)
        switch code {
        case SQLITE_ROW: return true
        case SQLITE_DONE: return false
        default: throw connection.error(code, "step")
        }
    }

    /// Runs a statement that returns no rows.
    func run() throws {
        while try step() {}
    }

    func reset() throws {
        try check(sqlite3_reset(handle), "reset")
        try check(sqlite3_clear_bindings(handle), "clear bindings")
    }

    func string(at column: Int32) -> String? {
        guard let text = sqlite3_column_text(handle, column) else { return nil }
        return String(cString: text)
    }

    func int(at column: Int32) -> Int? {
        guard sqlite3_column_type(handle, column) != SQLITE_NULL else { return nil }
        return Int(sqlite3_column_int64(handle, column))
    }

    func data(at column: Int32) -> Data {
        let count = Int(sqlite3_column_bytes(handle, column))
        guard count > 0, let bytes = sqlite3_column_blob(handle, column) else { return Data() }
        return Data(bytes: bytes, count: count)
    }

    private func check(_ code: Int32, _ context: String) throws {
        guard code == SQLITE_OK else { throw connection.error(code, context) }
    }
}
