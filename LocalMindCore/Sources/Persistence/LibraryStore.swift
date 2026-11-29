import Domain
import Foundation
import GRDB

public final class LibraryStore: Sendable {
    let database: DatabasePool

    public init(url: URL) throws {
        var configuration = Configuration()
        configuration.foreignKeysEnabled = true
        configuration.prepareDatabase { db in
            try db.execute(sql: "PRAGMA secure_delete = ON; PRAGMA temp_store = MEMORY; PRAGMA journal_size_limit = 0")
            db.add(function: DatabaseFunction("exact_identifier", argumentCount: 2, pure: true) { args in
                guard let identifier = String.fromDatabaseValue(args[0]), let text = String.fromDatabaseValue(args[1]) else {
                    return false
                }
                return ExactIdentifier.occurs(identifier, in: text)
            })
        }
        database = try DatabasePool(path: url.path, configuration: configuration)
        var migrator = DatabaseMigrator()
        migrator.registerMigration("library-v1") { db in
            try db.execute(sql: """
                CREATE TABLE documents (
                    id TEXT PRIMARY KEY NOT NULL,
                    title TEXT NOT NULL,
                    format TEXT NOT NULL,
                    digest TEXT NOT NULL UNIQUE,
                    active_version TEXT,
                    FOREIGN KEY (id, active_version) REFERENCES document_versions(document_id, id)
                );
                CREATE TABLE document_versions (
                    id TEXT PRIMARY KEY NOT NULL,
                    document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
                    parser TEXT NOT NULL,
                    UNIQUE(document_id, id)
                );
                CREATE TABLE chunks (
                    id INTEGER PRIMARY KEY,
                    version_id TEXT NOT NULL REFERENCES document_versions(id) ON DELETE CASCADE,
                    body TEXT NOT NULL CHECK(length(body) > 0),
                    locator BLOB NOT NULL
                );
                CREATE INDEX chunks_version ON chunks(version_id);
                CREATE VIRTUAL TABLE chunks_fts USING fts5(body, content='chunks', content_rowid='id', tokenize='unicode61');
                CREATE TRIGGER chunks_insert AFTER INSERT ON chunks BEGIN
                    INSERT INTO chunks_fts(rowid, body) VALUES (new.id, new.body);
                END;
                CREATE TRIGGER chunks_delete AFTER DELETE ON chunks BEGIN
                    INSERT INTO chunks_fts(chunks_fts, rowid, body) VALUES ('delete', old.id, old.body);
                END;
                CREATE TRIGGER chunks_update AFTER UPDATE ON chunks BEGIN
                    INSERT INTO chunks_fts(chunks_fts, rowid, body) VALUES ('delete', old.id, old.body);
                    INSERT INTO chunks_fts(rowid, body) VALUES (new.id, new.body);
                END;
                """)
        }
        migrator.registerMigration("indexing-jobs-v2", migrate: Self.indexingMigration)
        migrator.registerMigration("embeddings-v3", migrate: Self.vectorsMigration)
        migrator.registerMigration("references-v4", migrate: Self.referencesMigration)
        migrator.registerMigration("workspace-v5", migrate: Self.organizationMigration)
        migrator.registerMigration("secure-deletion-v6") { db in
            try db.execute(sql: """
                INSERT INTO chunks_fts(chunks_fts, rank) VALUES ('secure-delete', 1);
                INSERT INTO chunks_fts(chunks_fts) VALUES ('rebuild');
                """)
        }
        try migrator.migrate(database)
        try checkpointErasure()
    }

    public func checkpointErasure() throws {
        // A concurrent reader can pin the old WAL. Startup and the next purge retry truncation.
        do { try database.writeWithoutTransaction { try $0.checkpoint(.truncate) } }
        catch let error as DatabaseError where error.resultCode == .SQLITE_BUSY { return }
    }

    static func writeVersion(_ db: Database, document: LibraryDocument, parser: String, excerpts: [SourceExcerpt]) throws {
        guard !excerpts.isEmpty else { throw LibraryError.noText }
        let id = document.id.rawValue.uuidString
        let version = document.version.uuidString
        let previous: String?
        switch document.storage {
        case .imported:
            if let row = try Row.fetchOne(db, sql: "SELECT active_version FROM documents WHERE digest = ? AND id = ?", arguments: [document.digest, id]) {
                previous = row["active_version"]
            } else {
                if try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM documents WHERE digest = ?)", arguments: [document.digest]) == true {
                    throw LibraryError.duplicate
                }
                try db.execute(sql: "INSERT INTO documents(id, title, format, digest, content_digest, added_at) VALUES (?, ?, ?, ?, ?, ?)",
                               arguments: [id, document.title, document.format.rawValue, document.digest, document.digest,
                                           Int(Date.now.timeIntervalSince1970)])
                previous = nil
            }
        case .reference:
            guard let row = try Row.fetchOne(db, sql: "SELECT active_version FROM documents WHERE id = ? AND storage = 'reference'", arguments: [id]) else {
                throw CancellationError()
            }
            previous = row["active_version"]
        }
        try db.execute(sql: "INSERT INTO document_versions(id, document_id, parser) VALUES (?, ?, ?)",
                       arguments: [version, id, parser])
        let encoder = JSONEncoder()
        for excerpt in excerpts {
            try Task.checkCancellation()
            try db.execute(sql: "INSERT INTO chunks(version_id, body, locator) VALUES (?, ?, ?)",
                           arguments: [document.version.uuidString, excerpt.text, try encoder.encode(excerpt.location)])
        }
        try Task.checkCancellation()
        try db.execute(sql: "UPDATE documents SET active_version = ?, content_digest = ?, format = ?, status = 'ready' WHERE id = ?",
                       arguments: [version, document.digest, document.format.rawValue, id])
        try applyImportCollection(db, id: document.id)
        if let previous {
            try db.execute(sql: "DELETE FROM document_versions WHERE id = ?", arguments: [previous])
            if document.storage == .reference { try scheduleCleanup(db, id: id, version: previous) }
        }
    }

    public func documents() throws -> [LibraryDocument] {
        try database.read(Self.activeDocuments)
    }

    public func isCurrent(_ document: LibraryDocument) throws -> Bool {
        try database.read { db in
            try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM documents WHERE id = ? AND active_version = ? AND content_digest = ? AND status = 'ready')",
                              arguments: [document.id.rawValue.uuidString, document.version.uuidString, document.digest]) == true
        }
    }

    public func previewText(_ document: LibraryDocument) throws -> String {
        try database.read { db in
            try String.fetchAll(db, sql: """
                SELECT c.body FROM chunks AS c JOIN documents AS d ON d.active_version = c.version_id
                WHERE d.id = ? AND c.version_id = ? AND d.status = 'ready' ORDER BY c.id LIMIT 20
                """, arguments: [document.id.rawValue.uuidString, document.version.uuidString]).joined(separator: "\n")
        }
    }

    public func search(
        _ query: String, scope: SearchScope, limit: Int = 20,
        readable: @Sendable (LibraryDocument) -> Bool
    ) throws -> [SearchHit] {
        guard let match = KeywordQuery(query), limit > 0 else { return [] }
        return try database.read { db in
            let documents = try Self.scopedDocuments(db, scope: scope).filter(readable)
            guard !documents.isEmpty else { return [] }
            let byVersion = Dictionary(uniqueKeysWithValues: documents.map { ($0.version.uuidString, $0) })
            let encoder = JSONEncoder()
            let versionsJSON = String(decoding: try encoder.encode(documents.map { $0.version.uuidString }), as: UTF8.self)
            let identifiersJSON = String(decoding: try encoder.encode(match.identifiers), as: UTF8.self)
            let rows = try Row.fetchAll(db, sql: """
                SELECT c.id, c.version_id, c.body, c.locator,
                    EXISTS(SELECT 1 FROM json_each(?) AS terms WHERE exact_identifier(terms.value, c.body)) AS exact_hit
                FROM chunks_fts JOIN chunks AS c ON c.id = chunks_fts.rowid
                WHERE chunks_fts MATCH ? AND c.version_id IN (SELECT value FROM json_each(?))
                    AND (? = 0 OR exact_hit = 1)
                ORDER BY exact_hit DESC, bm25(chunks_fts), c.id LIMIT ?
                """, arguments: [identifiersJSON, match.expression, versionsJSON, match.identifierOnly, limit])
            return try rows.map { row in
                let version: String = row["version_id"]
                guard let document = byVersion[version] else { throw LibraryError.storage }
                return try Self.hit(row, document: document)
            }
        }
    }

    static func activeDocuments(_ db: Database) throws -> [LibraryDocument] {
        try Row.fetchAll(db, sql: """
            SELECT id, title, format, storage, content_digest, active_version AS version FROM documents
            WHERE active_version IS NOT NULL AND status = 'ready' ORDER BY title COLLATE NOCASE, id
            """).map(Self.document)
    }

    static func document(_ row: Row) throws -> LibraryDocument {
        guard let id = UUID(uuidString: row["id"]), let version = UUID(uuidString: row["version"]),
              let format = DocumentFormat(rawValue: row["format"]), let storage = DocumentStorage(rawValue: row["storage"]) else {
            throw LibraryError.storage
        }
        return LibraryDocument(id: DocumentID(id), version: version, title: row["title"], format: format,
                               digest: row["content_digest"], storage: storage)
    }

    static func hit(_ row: Row, document: LibraryDocument) throws -> SearchHit {
        let locator = try JSONDecoder().decode(SourceLocation.self, from: row["locator"])
        return SearchHit(id: row["id"], document: document, text: row["body"], location: locator)
    }
}
