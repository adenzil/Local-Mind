import Domain
import Foundation

extension ManagedLibrary {
    public func collections() throws -> [LibraryCollection] { try store.collections() }

    @discardableResult public func saveCollection(id: CollectionID? = nil, name: String) throws -> CollectionID {
        try store.saveCollection(id: id, name: name)
    }

    public func removeCollection(_ id: CollectionID) throws { try store.removeCollection(id) }

    public func setMembership(document: DocumentID, collection: CollectionID, included: Bool) throws {
        try store.setMembership(document: document, collection: collection, included: included)
    }

    public func reindex(_ entry: LibraryEntry) throws {
        if entry.document.storage == .reference {
            try reindexReference(entry.id)
        } else {
            let prior = entry.document
            let url = localURL(for: prior, under: files)
            guard try readAccess()(prior), try Self.copyAndDigest(from: url, to: nil) == prior.digest else {
                throw LibraryError.sourceUnavailable
            }
            try store.reindexImported(LibraryDocument(id: prior.id, version: UUID(), title: prior.title,
                                                     format: prior.format, digest: prior.digest))
        }
    }

    public func chats() throws -> [ChatSummary] { try store.chats(readable: readAccess()) }
    public func turns(in chat: UUID) throws -> [ChatTurn] { try store.turns(in: chat, readable: readAccess()) }
    public func historyRevision() throws -> Int64 { try store.historyRevision() }

    public func saveTurn(_ turn: ChatTurn, chat: UUID?, scope: SearchScope, revision: Int64, evidence: [SearchHit]) throws -> UUID {
        try validate(evidence)
        return try store.saveTurn(turn, chat: chat, scope: scope, revision: revision, evidence: evidence.map(\.document))
    }

    public func deleteChat(_ id: UUID) throws { try store.deleteChat(id) }
    public func clearHistory() throws { try store.clearHistory() }

    public func clearLibrary() throws {
        try store.clearLibrary()
        let children = try FileManager.default.contentsOfDirectory(at: files, includingPropertiesForKeys: nil)
        let ids = children.compactMap { UUID(uuidString: $0.lastPathComponent).map(DocumentID.init) }
        try store.queueCleanup(ids)
        try finishFileCleanup()
        try store.checkpointErasure()
    }

    public func storageUsage() throws -> Int64 {
        let root = files.deletingLastPathComponent()
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        guard let children = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys),
                                                             options: [.skipsHiddenFiles]) else { throw LibraryError.storage }
        var size: Int64 = 0
        for case let url as URL in children {
            try Task.checkCancellation()
            let metadata = try url.resourceValues(forKeys: keys)
            if metadata.isRegularFile == true && metadata.isSymbolicLink != true {
                size += Int64(metadata.fileSize ?? 0)
            }
        }
        return size
    }
}
