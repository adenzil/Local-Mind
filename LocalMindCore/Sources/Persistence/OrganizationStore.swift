import Domain
import Foundation
import GRDB

extension LibraryStore {
    static func organizationMigration(_ db: Database) throws {
        try db.execute(sql: """
            ALTER TABLE documents ADD COLUMN added_at INTEGER;
            ALTER TABLE indexing_jobs ADD COLUMN collection_id TEXT;
            UPDATE documents SET added_at = (SELECT ready_at FROM indexing_jobs j WHERE j.id = documents.id);
            CREATE TABLE collections (id TEXT PRIMARY KEY NOT NULL, name TEXT NOT NULL, name_key TEXT UNIQUE NOT NULL);
            CREATE TABLE collection_documents (
                collection_id TEXT NOT NULL REFERENCES collections(id) ON DELETE CASCADE,
                document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
                PRIMARY KEY (collection_id, document_id)
            );
            CREATE TABLE conversations (
                id TEXT PRIMARY KEY NOT NULL, title TEXT NOT NULL, scope BLOB NOT NULL, updated_at INTEGER NOT NULL
            );
            CREATE TABLE messages (
                id TEXT PRIMARY KEY NOT NULL, chat_id TEXT NOT NULL REFERENCES conversations(id) ON DELETE CASCADE,
                question TEXT NOT NULL, answer TEXT NOT NULL, citations BLOB NOT NULL, model TEXT NOT NULL
            );
            CREATE INDEX messages_chat ON messages(chat_id);
            CREATE TABLE message_evidence (
                message_id TEXT NOT NULL REFERENCES messages(id) ON DELETE CASCADE,
                document_id TEXT NOT NULL REFERENCES documents(id), version TEXT NOT NULL,
                PRIMARY KEY (message_id, document_id, version)
            );
            CREATE INDEX message_evidence_document ON message_evidence(document_id);
            CREATE TABLE history_revision (value INTEGER NOT NULL);
            INSERT INTO history_revision VALUES (0);
            CREATE TRIGGER purge_document_conversations BEFORE DELETE ON documents BEGIN
                DELETE FROM conversations WHERE id IN (
                    SELECT m.chat_id FROM messages m JOIN message_evidence e ON e.message_id = m.id WHERE e.document_id = old.id
                );
            END;
            CREATE TRIGGER revoke_conversations_on_confirmed_loss AFTER UPDATE OF active_version ON documents
            WHEN new.active_version IS NULL AND old.active_version IS NOT NULL BEGIN
                DELETE FROM conversations WHERE id IN (
                    SELECT m.chat_id FROM messages m JOIN message_evidence e ON e.message_id = m.id WHERE e.document_id = old.id
                );
            END;
            CREATE TRIGGER revision_membership_add AFTER INSERT ON collection_documents
            BEGIN UPDATE search_revision SET value = value + 1; END;
            CREATE TRIGGER revision_membership_remove AFTER DELETE ON collection_documents
            BEGIN UPDATE search_revision SET value = value + 1; END;
            """)
    }

    static func scopedDocuments(_ db: Database, scope: SearchScope) throws -> [LibraryDocument] {
        switch scope {
        case .all:
            return try activeDocuments(db)
        case .collection(let collection):
            let members = try Set(String.fetchAll(db, sql: "SELECT document_id FROM collection_documents WHERE collection_id = ?",
                                                  arguments: [collection.rawValue.uuidString]))
            return try activeDocuments(db).filter { members.contains($0.id.rawValue.uuidString) }
        case .documents(let ids):
            return try activeDocuments(db).filter { ids.contains($0.id) }
        case .formats(let base, let formats):
            return try scopedDocuments(db, scope: base).filter { formats.contains($0.format) }
        }
    }

    public func collections() throws -> [LibraryCollection] {
        try database.read { db in
            let membership = try Row.fetchAll(db, sql: "SELECT * FROM collection_documents")
            let groups = Dictionary(grouping: membership, by: { (row: Row) -> String in row["collection_id"] })
            return try Row.fetchAll(db, sql: "SELECT id, name FROM collections ORDER BY name_key").map { row in
                let value: String = row["id"]
                guard let id = UUID(uuidString: value) else { throw LibraryError.storage }
                let documents = try groups[value, default: []].map { member in
                    guard let document = UUID(uuidString: member["document_id"]) else { throw LibraryError.storage }
                    return DocumentID(document)
                }
                return LibraryCollection(id: CollectionID(id), name: row["name"], documents: Set(documents))
            }
        }
    }

    public func saveCollection(id: CollectionID? = nil, name: String) throws -> CollectionID {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 100 else { throw LibraryError.invalidCollection }
        let key = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        let collection = id ?? CollectionID()
        try database.write { db in
            let value = collection.rawValue.uuidString
            guard try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM collections WHERE name_key = ? AND id != ?)",
                                    arguments: [key, value]) != true else { throw LibraryError.invalidCollection }
            if id != nil {
                try db.execute(sql: "UPDATE collections SET name = ?, name_key = ? WHERE id = ?", arguments: [name, key, value])
                guard db.changesCount == 1 else { throw LibraryError.invalidCollection }
            } else {
                try db.execute(sql: "INSERT INTO collections VALUES (?, ?, ?)", arguments: [value, name, key])
            }
        }
        return collection
    }

    public func removeCollection(_ id: CollectionID) throws {
        try database.write { db in
            try db.execute(sql: "DELETE FROM collections WHERE id = ?", arguments: [id.rawValue.uuidString])
        }
    }

    public func setMembership(document: DocumentID, collection: CollectionID, included: Bool) throws {
        try database.write { db in
            let arguments: StatementArguments = [collection.rawValue.uuidString, document.rawValue.uuidString]
            if included {
                try db.execute(sql: """
                    INSERT OR IGNORE INTO collection_documents
                    SELECT ?, ? WHERE EXISTS(SELECT 1 FROM collections WHERE id = ?) AND EXISTS(SELECT 1 FROM documents WHERE id = ?)
                    """, arguments: [collection.rawValue.uuidString, document.rawValue.uuidString,
                                     collection.rawValue.uuidString, document.rawValue.uuidString])
            } else {
                try db.execute(sql: "DELETE FROM collection_documents WHERE collection_id = ? AND document_id = ?", arguments: arguments)
            }
        }
    }

    static func applyImportCollection(_ db: Database, id: DocumentID) throws {
        try db.execute(sql: """
            INSERT OR IGNORE INTO collection_documents
            SELECT c.id, j.id FROM indexing_jobs j JOIN collections c ON c.id = j.collection_id WHERE j.id = ?
            """, arguments: [id.rawValue.uuidString])
    }

    public func historyRevision() throws -> Int64 {
        try database.read { db in try Int64.fetchOne(db, sql: "SELECT value FROM history_revision") ?? 0 }
    }

    public func chats(readable: @Sendable (LibraryDocument) -> Bool) throws -> [ChatSummary] {
        try database.read { db in
            let visible = Set(try Self.activeDocuments(db).filter(readable).map { $0.id.rawValue.uuidString })
            let dependencyRows = try Row.fetchAll(db, sql: """
                SELECT DISTINCT m.chat_id, e.document_id FROM messages m JOIN message_evidence e ON e.message_id = m.id
                """)
            let dependencies = Dictionary(grouping: dependencyRows, by: { (row: Row) -> String in row["chat_id"] })
            var scopedIDs: [SearchScope: Set<String>] = [.all: visible]
            return try Row.fetchAll(db, sql: "SELECT * FROM conversations ORDER BY updated_at DESC, rowid DESC").map { row in
                let id: String = row["id"]
                guard let uuid = UUID(uuidString: id) else { throw LibraryError.storage }
                let scope = try JSONDecoder().decode(SearchScope.self, from: row["scope"])
                let eligible: Set<String>
                if let cached = scopedIDs[scope] {
                    eligible = cached
                } else {
                    eligible = try Set(Self.scopedDocuments(db, scope: scope).map { $0.id.rawValue.uuidString }).intersection(visible)
                    scopedIDs[scope] = eligible
                }
                let available = dependencies[id, default: []].allSatisfy { eligible.contains($0["document_id"]) }
                return ChatSummary(id: uuid, title: available ? row["title"] : "Sources unavailable", scope: scope, available: available)
            }
        }
    }

    public func turns(in chat: UUID, readable: @Sendable (LibraryDocument) -> Bool) throws -> [ChatTurn] {
        try database.read { db in
            guard let encoded = try Data.fetchOne(db, sql: "SELECT scope FROM conversations WHERE id = ?", arguments: [chat.uuidString]) else {
                throw LibraryError.sourceUnavailable
            }
            let scope = try JSONDecoder().decode(SearchScope.self, from: encoded)
            let visible = Set(try Self.scopedDocuments(db, scope: scope).filter(readable).map { $0.id.rawValue.uuidString })
            let evidence = try String.fetchAll(db, sql: """
                SELECT DISTINCT e.document_id FROM message_evidence e JOIN messages m ON m.id = e.message_id WHERE m.chat_id = ?
                """, arguments: [chat.uuidString])
            guard evidence.allSatisfy(visible.contains) else { throw LibraryError.sourceUnavailable }
            return try Row.fetchAll(db, sql: "SELECT * FROM messages WHERE chat_id = ? ORDER BY rowid", arguments: [chat.uuidString]).map { row in
                guard let id = UUID(uuidString: row["id"]) else { throw LibraryError.storage }
                return ChatTurn(id: id, question: row["question"], answer: row["answer"],
                                citations: try JSONDecoder().decode([CitationSnapshot].self, from: row["citations"]))
            }
        }
    }

    public func saveTurn(_ turn: ChatTurn, chat: UUID?, scope: SearchScope, revision: Int64, evidence: [LibraryDocument]) throws -> UUID {
        let id = chat ?? UUID()
        let ids = Set(evidence)
        guard !turn.citations.isEmpty, turn.citations.allSatisfy({ ids.contains($0.source.document) }) else {
            throw LibraryError.sourceUnavailable
        }
        return try database.write { db in
            try Task.checkCancellation()
            guard try Int64.fetchOne(db, sql: "SELECT value FROM history_revision") == revision else { throw CancellationError() }
            let scoped = Set(try Self.scopedDocuments(db, scope: scope))
            guard ids.isSubset(of: scoped) else { throw LibraryError.sourceUnavailable }
            let encoder = JSONEncoder()
            let now = Int(Date.now.timeIntervalSince1970)
            if let chat {
                guard let prior = try Data.fetchOne(db, sql: "SELECT scope FROM conversations WHERE id = ?", arguments: [chat.uuidString]),
                      try JSONDecoder().decode(SearchScope.self, from: prior) == scope else { throw CancellationError() }
                try db.execute(sql: "UPDATE conversations SET updated_at = ? WHERE id = ?", arguments: [now, chat.uuidString])
            } else {
                try db.execute(sql: "INSERT INTO conversations VALUES (?, ?, ?, ?)",
                               arguments: [id.uuidString, String(turn.question.prefix(65)), try encoder.encode(scope), now])
            }
            try db.execute(sql: "INSERT INTO messages VALUES (?, ?, ?, ?, ?, 'apple-system')", arguments: [
                turn.id.uuidString, id.uuidString, turn.question, turn.answer, try encoder.encode(turn.citations),
            ])
            for document in Set(ids.map({ EvidenceKey(id: $0.id, version: $0.version) })) {
                try db.execute(sql: "INSERT INTO message_evidence VALUES (?, ?, ?)", arguments: [
                    turn.id.uuidString, document.id.rawValue.uuidString, document.version.uuidString,
                ])
            }
            try Task.checkCancellation()
            return id
        }
    }

    public func deleteChat(_ id: UUID) throws {
        try database.write { db in
            try db.execute(sql: "DELETE FROM conversations WHERE id = ?", arguments: [id.uuidString])
        }
        try checkpointErasure()
    }

    public func clearHistory() throws {
        try database.write { db in
            try db.execute(sql: "UPDATE history_revision SET value = value + 1; DELETE FROM conversations")
        }
        try checkpointErasure()
    }

    public func clearLibrary() throws {
        try database.write { db in
            try db.execute(sql: """
                UPDATE history_revision SET value = value + 1;
                DELETE FROM conversations;
                INSERT OR IGNORE INTO pending_cleanup SELECT id, '' FROM documents;
                INSERT OR IGNORE INTO pending_cleanup SELECT id, '' FROM indexing_jobs;
                DELETE FROM indexing_jobs;
                UPDATE documents SET active_version = NULL;
                DELETE FROM documents;
                DELETE FROM watched_folders;
                DELETE FROM collections;
                """)
        }
    }

    public func queueCleanup(_ ids: [DocumentID]) throws {
        try database.write { db in
            for id in ids { try Self.scheduleCleanup(db, id: id.rawValue.uuidString) }
        }
    }
}

private struct EvidenceKey: Hashable {
    let id: DocumentID
    let version: UUID
}
