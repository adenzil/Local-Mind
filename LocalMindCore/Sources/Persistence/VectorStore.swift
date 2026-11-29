import Domain
import Foundation
import GRDB

extension LibraryStore {
    static func vectorsMigration(_ db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE search_revision (value INTEGER NOT NULL);
            INSERT INTO search_revision VALUES (0);
            CREATE TABLE embeddings (
                chunk_id INTEGER NOT NULL REFERENCES chunks(id) ON DELETE CASCADE,
                fingerprint TEXT NOT NULL,
                ordinal INTEGER NOT NULL,
                dimensions INTEGER NOT NULL CHECK(dimensions > 0),
                vector BLOB NOT NULL CHECK(length(vector) = dimensions * 4),
                PRIMARY KEY (chunk_id, fingerprint, ordinal)
            );
            CREATE INDEX embeddings_model ON embeddings(fingerprint, dimensions);
            CREATE TRIGGER revision_publish AFTER UPDATE OF active_version ON documents BEGIN
                UPDATE search_revision SET value = value + 1;
            END;
            CREATE TRIGGER revision_remove AFTER DELETE ON documents BEGIN
                UPDATE search_revision SET value = value + 1;
            END;
            CREATE TRIGGER revision_embed AFTER INSERT ON embeddings BEGIN
                UPDATE search_revision SET value = value + 1;
            END;
            CREATE TRIGGER revision_unembed AFTER DELETE ON embeddings BEGIN
                UPDATE search_revision SET value = value + 1;
            END;
            """)
    }

    public func vectorVisibility(scope: SearchScope, readable: @Sendable (LibraryDocument) -> Bool) throws -> VectorVisibility {
        try database.read { db in
            let documents = try Self.scopedDocuments(db, scope: scope).filter(readable)
            let versions = Set(documents.map(\.version))
            let revision = try Int64.fetchOne(db, sql: "SELECT value FROM search_revision") ?? 0
            let versionJSON = try Self.versionJSON(documents)
            let count = try Int.fetchOne(db, sql: """
                SELECT count(*) FROM chunks WHERE version_id IN (SELECT value FROM json_each(?))
                """, arguments: [versionJSON]) ?? 0
            return VectorVisibility(revision: revision, versions: versions, passageCount: count)
        }
    }

    public func vectorSnapshot(for descriptor: EmbeddingDescriptor) throws -> VectorSnapshot {
        try database.read { db in
            let revision = try Int64.fetchOne(db, sql: "SELECT value FROM search_revision") ?? 0
            let documents = try Self.activeDocuments(db)
            let byVersion = Dictionary(uniqueKeysWithValues: documents.map { ($0.version.uuidString, $0) })
            let rows = try Row.fetchAll(db, sql: """
                SELECT c.id, c.version_id, c.body, c.locator, e.vector FROM embeddings AS e
                JOIN chunks AS c ON c.id = e.chunk_id
                JOIN documents AS d ON d.active_version = c.version_id
                WHERE e.fingerprint = ? AND e.dimensions = ? AND d.status = 'ready' ORDER BY c.id, e.ordinal
                """, arguments: [descriptor.fingerprint, descriptor.dimensions])
            let records = try rows.map { row in
                let version: String = row["version_id"]
                guard let document = byVersion[version] else { throw LibraryError.storage }
                let data: Data = row["vector"]
                let values = data.withUnsafeBytes { bytes in
                    (0..<descriptor.dimensions).map {
                        Float(bitPattern: UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: $0 * 4, as: UInt32.self)))
                    }
                }
                return try VectorRecord(hit: Self.hit(row, document: document), values: values)
            }
            return VectorSnapshot(revision: revision, records: records)
        }
    }

    public func unembeddedPassages(for descriptor: EmbeddingDescriptor, limit: Int,
                                    readable: @Sendable (LibraryDocument) -> Bool) throws -> [SearchHit] {
        try database.read { db in
            let documents = try Self.activeDocuments(db).filter(readable)
            let byVersion = Dictionary(uniqueKeysWithValues: documents.map { ($0.version.uuidString, $0) })
            let rows = try Row.fetchAll(db, sql: """
                SELECT c.id, c.version_id, c.body, c.locator FROM chunks AS c
                WHERE c.version_id IN (SELECT value FROM json_each(?))
                AND NOT EXISTS(
                    SELECT 1 FROM embeddings e WHERE e.chunk_id = c.id AND e.fingerprint = ? AND e.dimensions = ?
                ) ORDER BY c.id LIMIT ?
                """, arguments: [try Self.versionJSON(documents), descriptor.fingerprint, descriptor.dimensions, limit])
            return try rows.map { row in
                let version: String = row["version_id"]
                guard let document = byVersion[version] else { throw LibraryError.storage }
                return try Self.hit(row, document: document)
            }
        }
    }

    public func saveEmbeddings(_ vectors: [[Float]], for hit: SearchHit, descriptor: EmbeddingDescriptor) throws {
        guard !vectors.isEmpty, vectors.allSatisfy({ vector in
            vector.count == descriptor.dimensions && vector.allSatisfy(\.isFinite) &&
                abs(vector.reduce(Float(0)) { $0 + $1 * $1 } - 1) < 0.005
        }) else { throw SemanticError.invalidVector }

        try database.write { db in
            let current = try Bool.fetchOne(db, sql: """
                SELECT EXISTS(SELECT 1 FROM chunks AS c JOIN documents AS d ON d.active_version = c.version_id
                WHERE c.id = ? AND c.version_id = ? AND d.id = ? AND d.status = 'ready')
                """, arguments: [hit.id, hit.document.version.uuidString, hit.document.id.rawValue.uuidString])
            guard current == true else { return }
            try db.execute(sql: "DELETE FROM embeddings WHERE chunk_id = ? AND fingerprint = ?", arguments: [hit.id, descriptor.fingerprint])
            for (ordinal, vector) in vectors.enumerated() {
                try Task.checkCancellation()
                let bits = vector.map { $0.bitPattern.littleEndian }
                let data = bits.withUnsafeBytes { Data($0) }
                try db.execute(sql: "INSERT INTO embeddings VALUES (?, ?, ?, ?, ?)",
                               arguments: [hit.id, descriptor.fingerprint, ordinal, descriptor.dimensions, data])
            }
        }
    }

    private static func versionJSON(_ documents: [LibraryDocument]) throws -> String {
        String(decoding: try JSONEncoder().encode(documents.map { $0.version.uuidString }), as: UTF8.self)
    }
}
