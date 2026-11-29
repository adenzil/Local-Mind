import Domain
import Foundation
import GRDB

public struct ReferenceSource: Sendable {
    public let id: DocumentID
    public var folderID: UUID?
    public var bookmark: Data?
    public var path: String
    public var identity: String
    public var stamp: String

    public init(id: DocumentID, folderID: UUID?, bookmark: Data?, path: String, identity: String, stamp: String) {
        self.id = id
        self.folderID = folderID
        self.bookmark = bookmark
        self.path = path
        self.identity = identity
        self.stamp = stamp
    }
}

public struct FolderRecord: Sendable {
    public let folder: WatchedFolder
    public let bookmark: Data

    public init(folder: WatchedFolder, bookmark: Data) {
        self.folder = folder
        self.bookmark = bookmark
    }
}

public struct CleanupRecord: Sendable {
    public let id: DocumentID
    public let version: UUID?
}

extension LibraryStore {
    static func referencesMigration(_ db: Database) throws {
        try db.execute(sql: """
            ALTER TABLE documents ADD COLUMN content_digest TEXT NOT NULL DEFAULT '';
            UPDATE documents SET content_digest = digest;
            ALTER TABLE documents ADD COLUMN status TEXT NOT NULL DEFAULT 'ready';
            ALTER TABLE documents ADD COLUMN storage TEXT NOT NULL DEFAULT 'imported';
            ALTER TABLE indexing_jobs ADD COLUMN storage TEXT NOT NULL DEFAULT 'imported';
            CREATE TABLE watched_folders (
                id TEXT PRIMARY KEY NOT NULL, title TEXT NOT NULL, bookmark BLOB NOT NULL,
                recursive INTEGER NOT NULL, available INTEGER NOT NULL
            );
            CREATE TABLE reference_sources (
                document_id TEXT PRIMARY KEY NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
                folder_id TEXT REFERENCES watched_folders(id) ON DELETE CASCADE,
                bookmark BLOB, path TEXT NOT NULL, identity TEXT NOT NULL, stamp TEXT NOT NULL,
                CHECK ((folder_id IS NULL) != (bookmark IS NULL))
            );
            CREATE INDEX reference_folder ON reference_sources(folder_id);
            CREATE TABLE folder_exclusions (
                folder_id TEXT NOT NULL REFERENCES watched_folders(id) ON DELETE CASCADE,
                path TEXT NOT NULL, identity TEXT NOT NULL, PRIMARY KEY (folder_id, path, identity)
            );
            CREATE TABLE pending_cleanup (
                document_id TEXT NOT NULL, version TEXT NOT NULL, PRIMARY KEY (document_id, version)
            );
            CREATE TRIGGER revision_status AFTER UPDATE OF status ON documents
            WHEN old.status != new.status BEGIN UPDATE search_revision SET value = value + 1; END;
            """)
    }

    public func entries() throws -> [LibraryEntry] {
        try database.read { db in
            try Row.fetchAll(db, sql: """
                SELECT d.id, d.title, d.format, d.storage, d.content_digest, d.added_at,
                       coalesce(d.active_version, j.version, d.id) AS version,
                       d.status, r.folder_id
                FROM documents d LEFT JOIN reference_sources r ON d.id = r.document_id
                LEFT JOIN indexing_jobs j ON d.id = j.id
                ORDER BY d.title COLLATE NOCASE, d.id
                """).map { row in
                    let folder: String? = row["folder_id"]
                    let added: Int? = row["added_at"]
                    guard let status = LibraryEntry.Status(rawValue: row["status"]) else { throw LibraryError.storage }
                    return LibraryEntry(document: try Self.document(row), status: status, folderID: folder.flatMap(UUID.init(uuidString:)),
                                        added: added.map { Date(timeIntervalSince1970: Double($0)) })
                }
        }
    }

    public func references() throws -> [ReferenceSource] {
        try database.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM reference_sources").map { row in
                guard let id = UUID(uuidString: row["document_id"]) else { throw LibraryError.storage }
                let folder: String? = row["folder_id"]
                return ReferenceSource(id: DocumentID(id), folderID: folder.flatMap(UUID.init(uuidString:)),
                                       bookmark: row["bookmark"], path: row["path"], identity: row["identity"], stamp: row["stamp"])
            }
        }
    }

    public func folders() throws -> [FolderRecord] {
        try database.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM watched_folders ORDER BY title COLLATE NOCASE, id").map { row in
                guard let id = UUID(uuidString: row["id"]) else { throw LibraryError.storage }
                let folder = WatchedFolder(id: id, title: row["title"], recursive: row["recursive"], available: row["available"])
                return FolderRecord(folder: folder, bookmark: row["bookmark"])
            }
        }
    }

    public func saveFolder(_ record: FolderRecord) throws {
        try database.write { db in
            try db.execute(sql: """
                INSERT INTO watched_folders VALUES (?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET title = excluded.title, bookmark = excluded.bookmark,
                    recursive = excluded.recursive, available = excluded.available
                """, arguments: [record.folder.id.uuidString, record.folder.title, record.bookmark,
                                 record.folder.recursive, record.folder.available])
        }
    }

    public func exclusions(in folder: UUID) throws -> [(path: String, identity: String)] {
        try database.read { db in
            try Row.fetchAll(db, sql: "SELECT path, identity FROM folder_exclusions WHERE folder_id = ?",
                             arguments: [folder.uuidString]).map { ($0["path"], $0["identity"]) }
        }
    }

    public func restoreExclusions(in folder: UUID) throws {
        try database.write { db in
            try db.execute(sql: "DELETE FROM folder_exclusions WHERE folder_id = ?", arguments: [folder.uuidString])
        }
    }

    public func stageReference(_ source: ReferenceSource, candidate: LibraryDocument, collection: CollectionID? = nil) throws {
        try database.write { db in
            let id = source.id.rawValue.uuidString
            try Self.fenceJob(db, id: id)
            try db.execute(sql: """
                INSERT INTO documents(id, title, format, digest, content_digest, status, storage, added_at)
                VALUES (?, ?, ?, ?, '', 'pending', 'reference', ?)
                ON CONFLICT(id) DO UPDATE SET title = excluded.title, status = 'stale'
                """, arguments: [id, candidate.title, candidate.format.rawValue, "reference:" + id, Int(Date.now.timeIntervalSince1970)])
            try Self.writeReference(db, source)
            try Self.insertJob(db, candidate, now: .now, collection: collection)
        }
    }

    public func updateReference(_ source: ReferenceSource, title: String, restoreVersion: Bool) throws {
        try database.write { db in
            let id = source.id.rawValue.uuidString
            try Self.writeReference(db, source)
            try db.execute(sql: """
                UPDATE documents SET title = ?, status = CASE
                    WHEN ? AND active_version IS NOT NULL THEN 'ready' ELSE status END WHERE id = ?
                """, arguments: [title, restoreVersion, id])
        }
    }

    private static func writeReference(_ db: Database, _ source: ReferenceSource) throws {
        try db.execute(sql: """
            INSERT INTO reference_sources VALUES (?, ?, ?, ?, ?, ?)
            ON CONFLICT(document_id) DO UPDATE SET bookmark = excluded.bookmark, path = excluded.path,
                identity = excluded.identity, stamp = excluded.stamp
            """, arguments: [source.id.rawValue.uuidString, source.folderID?.uuidString, source.bookmark,
                             source.path, source.identity, source.stamp])
    }

    public func markReference(_ id: DocumentID, status: LibraryEntry.Status, purgeVersion: Bool = false) throws {
        try database.write { db in
            let id = id.rawValue.uuidString
            try Self.fenceJob(db, id: id)
            if purgeVersion {
                let version = try String.fetchOne(db, sql: "SELECT active_version FROM documents WHERE id = ?", arguments: [id])
                if let version { try Self.scheduleCleanup(db, id: id, version: version) }
                try db.execute(sql: "UPDATE documents SET active_version = NULL WHERE id = ?", arguments: [id])
                try db.execute(sql: "DELETE FROM document_versions WHERE document_id = ?", arguments: [id])
                try db.execute(sql: "UPDATE reference_sources SET stamp = '' WHERE document_id = ?", arguments: [id])
            }
            try db.execute(sql: "UPDATE documents SET status = ? WHERE id = ?", arguments: [status.rawValue, id])
        }
    }

    public func removeDocument(_ id: DocumentID) throws {
        try database.write { db in try Self.removeDocument(db, id.rawValue.uuidString, rejectReappearance: true) }
    }

    public func removeFolder(_ id: UUID) throws {
        try database.write { db in
            let ids = try String.fetchAll(db, sql: "SELECT document_id FROM reference_sources WHERE folder_id = ?",
                                          arguments: [id.uuidString])
            for document in ids { try Self.removeDocument(db, document, rejectReappearance: false) }
            try db.execute(sql: "DELETE FROM watched_folders WHERE id = ?", arguments: [id.uuidString])
        }
    }

    private static func removeDocument(_ db: Database, _ id: String, rejectReappearance: Bool) throws {
        if rejectReappearance {
            try db.execute(sql: """
                INSERT OR IGNORE INTO folder_exclusions
                SELECT folder_id, path, identity FROM reference_sources WHERE document_id = ? AND folder_id IS NOT NULL
                """, arguments: [id])
        }
        try db.execute(sql: "DELETE FROM indexing_jobs WHERE id = ?", arguments: [id])
        try db.execute(sql: "UPDATE documents SET active_version = NULL WHERE id = ?", arguments: [id])
        try db.execute(sql: "DELETE FROM documents WHERE id = ?", arguments: [id])
        try scheduleCleanup(db, id: id)
    }

    static func fenceJob(_ db: Database, id: String) throws {
        let version = try String.fetchOne(db, sql: """
            SELECT j.version FROM indexing_jobs j JOIN documents d ON d.id = j.id
            WHERE j.id = ? AND j.storage = 'reference' AND j.version IS NOT d.active_version
            """, arguments: [id])
        if let version { try scheduleCleanup(db, id: id, version: version) }
        try db.execute(sql: "DELETE FROM indexing_jobs WHERE id = ?", arguments: [id])
    }

    static func scheduleCleanup(_ db: Database, id: String, version: String = "") throws {
        try db.execute(sql: "INSERT OR IGNORE INTO pending_cleanup VALUES (?, ?)", arguments: [id, version])
    }

    public func cleanupPending() throws -> [CleanupRecord] {
        try database.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM pending_cleanup").map { row in
                guard let id = UUID(uuidString: row["document_id"]) else { throw LibraryError.storage }
                let text: String = row["version"]
                let version = UUID(uuidString: text)
                guard version != nil || text.isEmpty else { throw LibraryError.storage }
                return CleanupRecord(id: DocumentID(id), version: version)
            }
        }
    }

    public func finishCleanup(_ item: CleanupRecord) throws {
        try database.write { db in
            try db.execute(sql: "DELETE FROM pending_cleanup WHERE document_id = ? AND version = ?",
                           arguments: [item.id.rawValue.uuidString, item.version?.uuidString ?? ""])
        }
    }
}
