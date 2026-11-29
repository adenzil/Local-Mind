import DocumentProcessing
import Domain
import Foundation
import GRDB
@testable import Persistence
import Testing

@Suite struct ErasureTests {
    @Test func deletingDocumentPurgesSearchEvidenceAndCheckpointsWAL() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let original = root.appending(component: "fixture.txt")
        let marker = "bluestonepurgemarker"
        let quote = "Synthetic source \(marker) confirms the agreed total."
        let question = "What does \(marker) confirm?"
        try Data(quote.utf8).write(to: original)
        let library = try ManagedLibrary(root: root.appending(component: "store"))
        let pending = try await library.enqueue(original)
        #expect(try await library.runNextJob())
        let hits = try await library.search(marker)
        let hit = try #require(hits.first)
        let descriptor = EmbeddingDescriptor(fingerprint: "synthetic-erasure", dimensions: 2)
        try await library.saveEmbeddings([[1, 0]], for: hit, descriptor: descriptor)
        let revision = try await library.historyRevision()
        let turn = ChatTurn(question: question, answer: "It confirms the total.", citations: [.init(id: "S1", quote: quote, source: hit)])
        _ = try await library.saveTurn(turn, chat: nil, scope: .all, revision: revision, evidence: hits)
        await #expect(try library.vectorSnapshot(for: descriptor).records.count == 1)

        try await library.remove(pending.id)
        #expect(try await library.search(marker).isEmpty)
        #expect(try await library.chats().isEmpty)
        #expect(try await library.vectorSnapshot(for: descriptor).records.isEmpty)
        #expect(try String(contentsOf: original, encoding: .utf8) == quote)

        let location = root.appending(path: "store/Database/localmind.sqlite")
        let wal = location.deletingLastPathComponent().appending(component: "localmind.sqlite-wal")
        let size = try? wal.resourceValues(forKeys: [.fileSizeKey]).fileSize
        #expect((size ?? 0) == 0)
        #expect(try Data(contentsOf: location).range(of: Data(marker.utf8)) == nil)
        try inspectStore(location)
    }

    private func inspectStore(_ location: URL) throws {
        let store = try LibraryStore(url: location)
        try store.database.write { db in
            #expect(try Int.fetchOne(db, sql: "PRAGMA secure_delete") == 1)
            #expect(try Int.fetchOne(db, sql: "SELECT v FROM chunks_fts_config WHERE k = 'secure-delete'") == 1)
            #expect(try Row.fetchAll(db, sql: "PRAGMA foreign_key_check").isEmpty)
            #expect(try String.fetchAll(db, sql: "PRAGMA integrity_check") == ["ok"])
            try db.execute(sql: "INSERT INTO chunks_fts(chunks_fts, rank) VALUES ('integrity-check', 1)")
            for table in ["documents", "document_versions", "chunks", "chunks_fts", "embeddings", "conversations",
                          "messages", "message_evidence", "pending_cleanup", "indexing_jobs"] {
                #expect(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM \(table)") == 0)
            }
        }
        try store.checkpointErasure()
    }
}
