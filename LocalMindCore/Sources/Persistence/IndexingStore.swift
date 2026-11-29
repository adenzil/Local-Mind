import Domain
import Foundation
import GRDB

public struct IndexingLease: Sendable {
    public let job: IndexingJob
    let token: String
}

extension LibraryStore {
    static let leaseDuration = 90
    static let maxAttempts = 3

    static func indexingMigration(_ db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE indexing_jobs (
                id TEXT PRIMARY KEY NOT NULL,
                version TEXT NOT NULL,
                title TEXT NOT NULL,
                format TEXT NOT NULL,
                digest TEXT NOT NULL,
                state TEXT NOT NULL CHECK(state IN ('pending','extracting','committing','retryWaiting','completed','failed','cancelled')),
                attempts INTEGER NOT NULL DEFAULT 0,
                done INTEGER NOT NULL DEFAULT 0,
                total INTEGER NOT NULL DEFAULT 0,
                warnings INTEGER NOT NULL DEFAULT 0,
                error TEXT,
                lease_token TEXT,
                lease_expires INTEGER,
                ready_at INTEGER NOT NULL
            );
            CREATE INDEX indexing_ready ON indexing_jobs(state, ready_at);
            CREATE INDEX indexing_digest ON indexing_jobs(digest);
            """)
    }

    public func queue(_ document: LibraryDocument, now: Date = .now, collection: CollectionID? = nil) throws {
        try database.write { db in
            let duplicate = try Bool.fetchOne(db, sql: """
                SELECT EXISTS(SELECT 1 FROM documents WHERE digest = ?)
                    OR EXISTS(SELECT 1 FROM indexing_jobs WHERE digest = ? AND storage = 'imported' AND state NOT IN ('cancelled', 'failed', 'completed'))
                """, arguments: [document.digest, document.digest])
            guard duplicate != true else { throw LibraryError.duplicate }
            try Self.insertJob(db, document, now: now, collection: collection)
        }
    }

    static func insertJob(_ db: Database, _ document: LibraryDocument, now: Date, collection: CollectionID? = nil) throws {
        try db.execute(sql: """
            INSERT INTO indexing_jobs(id, version, title, format, digest, storage, state, ready_at, collection_id)
            VALUES (?, ?, ?, ?, ?, ?, 'pending', ?, ?)
            """, arguments: [document.id.rawValue.uuidString, document.version.uuidString, document.title,
                             document.format.rawValue, document.digest, document.storage.rawValue, Self.seconds(now), collection?.rawValue.uuidString])
    }

    public func jobs() throws -> [IndexingJob] {
        try database.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM indexing_jobs ORDER BY rowid DESC").map(Self.job)
        }
    }

    public func claim(now: Date = .now) throws -> IndexingLease? {
        try database.write { db in
            let instant = Self.seconds(now)
            try db.execute(sql: """
                UPDATE indexing_jobs SET state = CASE WHEN attempts >= ? THEN 'failed' ELSE 'pending' END,
                    lease_token = NULL, lease_expires = NULL, ready_at = ?, error = 'storage'
                WHERE state IN ('extracting','committing') AND lease_expires <= ?
                """, arguments: [Self.maxAttempts, instant, instant])
            guard let row = try Row.fetchOne(db, sql: """
                SELECT * FROM indexing_jobs
                WHERE state IN ('pending','retryWaiting') AND ready_at <= ?
                 AND NOT EXISTS(SELECT 1 FROM indexing_jobs WHERE state IN ('extracting','committing'))
                ORDER BY rowid LIMIT 1
                """, arguments: [instant]) else { return nil }
            let id: String = row["id"]
            let token = UUID().uuidString
            try db.execute(sql: """
                UPDATE indexing_jobs SET state = 'extracting', attempts = attempts + 1, done = 0, total = 0,
                    error = NULL, lease_token = ?, lease_expires = ? WHERE id = ?
                """, arguments: [token, instant + Self.leaseDuration, id])
            guard let claimed = try Row.fetchOne(db, sql: "SELECT * FROM indexing_jobs WHERE id = ?", arguments: [id]) else {
                throw LibraryError.storage
            }
            return try IndexingLease(job: Self.job(claimed), token: token)
        }
    }

    public func nextWake() throws -> Date? {
        try database.read { db in
            let deadline = try Int.fetchOne(db, sql: """
                SELECT coalesce(MIN(CASE WHEN state IN ('extracting','committing') THEN lease_expires END), MIN(ready_at))
                FROM indexing_jobs WHERE state IN ('pending','retryWaiting','extracting','committing')
                """)
            return deadline.map { Date(timeIntervalSince1970: Double($0)) }
        }
    }

    public func progress(_ lease: IndexingLease, done: Int, total: Int, now: Date = .now) throws {
        try database.write { db in
            let instant = Self.seconds(now)
            try db.execute(sql: """
                UPDATE indexing_jobs SET done = ?, total = ?, lease_expires = ?
                WHERE id = ? AND lease_token = ? AND state = 'extracting' AND lease_expires > ?
                """, arguments: [done, total, instant + Self.leaseDuration, lease.job.id.rawValue.uuidString, lease.token, instant])
            guard db.changesCount == 1 else { throw CancellationError() }
        }
    }

    public func beginCommit(_ lease: IndexingLease, now: Date = .now) throws {
        try database.write { db in
            let instant = Self.seconds(now)
            try db.execute(sql: """
                UPDATE indexing_jobs SET state = 'committing', lease_expires = ?
                WHERE id = ? AND lease_token = ? AND state = 'extracting' AND lease_expires > ?
                """, arguments: [instant + Self.leaseDuration, lease.job.id.rawValue.uuidString, lease.token, instant])
            guard db.changesCount == 1 else { throw CancellationError() }
        }
    }

    public func publish(_ lease: IndexingLease, parser: String, excerpts: [SourceExcerpt], warnings: Int,
                        now: Date = .now) throws {
        try database.write { db in
            try db.execute(sql: """
                UPDATE indexing_jobs SET state = 'completed', warnings = ?, lease_token = NULL, lease_expires = NULL
                WHERE id = ? AND lease_token = ? AND state = 'committing' AND lease_expires > ?
                """, arguments: [warnings, lease.job.id.rawValue.uuidString, lease.token, Self.seconds(now)])
            guard db.changesCount == 1 else { throw CancellationError() }
            try Self.writeVersion(db, document: lease.job.document, parser: parser, excerpts: excerpts)
        }
    }

    @discardableResult public func fail(_ lease: IndexingLease, error: LibraryError, now: Date = .now) throws -> Bool {
        try database.write { db in
            let instant = Self.seconds(now)
            let retry = error == .storage && lease.job.attempts < Self.maxAttempts
            try db.execute(sql: """
                UPDATE indexing_jobs SET state = ?, error = ?, ready_at = ?, lease_token = NULL, lease_expires = NULL
                WHERE id = ? AND lease_token = ? AND state IN ('extracting','committing')
                """, arguments: [
                    retry ? "retryWaiting" : "failed", error.rawValue,
                    instant + (retry ? (1 << lease.job.attempts) : 0), lease.job.id.rawValue.uuidString, lease.token,
                ])
            let changed = db.changesCount == 1
            if changed && !retry {
                try db.execute(sql: "UPDATE documents SET status = 'failed' WHERE id = ? AND status != 'ready'",
                               arguments: [lease.job.id.rawValue.uuidString])
            }
            return changed
        }
    }

    public func reindexImported(_ document: LibraryDocument) throws {
        try database.write { db in
            let id = document.id.rawValue.uuidString
            try db.execute(sql: "UPDATE documents SET status = 'stale' WHERE id = ? AND storage = 'imported' AND content_digest = ?",
                           arguments: [id, document.digest])
            guard db.changesCount == 1 else { throw LibraryError.sourceUnavailable }
            try Self.fenceJob(db, id: id)
            try Self.insertJob(db, document, now: .now)
        }
    }

    public func cancel(_ id: DocumentID) throws {
        try database.write { db in
            try db.execute(sql: """
                UPDATE indexing_jobs SET state = 'cancelled', lease_token = NULL, lease_expires = NULL
                WHERE id = ? AND state IN ('pending','extracting','committing','retryWaiting')
                """, arguments: [id.rawValue.uuidString])
        }
    }

    public func retry(_ id: DocumentID, now: Date = .now) throws {
        try database.write { db in
            try db.execute(sql: """
                UPDATE indexing_jobs SET state = 'pending', attempts = 0, error = NULL, ready_at = ?
                WHERE id = ? AND state = 'failed' AND error = 'storage'
                """, arguments: [Self.seconds(now), id.rawValue.uuidString])
        }
    }

    private static func job(_ row: Row) throws -> IndexingJob {
        guard let id = UUID(uuidString: row["id"]), let version = UUID(uuidString: row["version"]),
              let format = DocumentFormat(rawValue: row["format"]), let state = IndexingJob.State(rawValue: row["state"]),
              let storage = DocumentStorage(rawValue: row["storage"]) else {
            throw LibraryError.storage
        }
        let error: String? = row["error"]
        return IndexingJob(
            document: LibraryDocument(id: DocumentID(id), version: version, title: row["title"], format: format, digest: row["digest"], storage: storage),
            state: state, attempts: row["attempts"], completedUnits: row["done"], totalUnits: row["total"],
            warnings: row["warnings"], error: error.flatMap(LibraryError.init(rawValue:))
        )
    }

    private static func seconds(_ date: Date) -> Int { Int(date.timeIntervalSince1970) }
}
