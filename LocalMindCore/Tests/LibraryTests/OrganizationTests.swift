import DocumentProcessing
import Domain
import Foundation
import Testing

@Suite struct OrganizationTests {
    @Test func importMembershipAndFormatsRestrictSearch() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try ManagedLibrary(root: root.appending(component: "library"))
        let research = try await library.saveCollection(name: "Research")
        let finance = try await library.saveCollection(name: "Finance")
        await #expect(throws: LibraryError.invalidCollection) { try await library.saveCollection(name: "rÉsearch ") }
        let first = try await fixture("alpha.txt", text: "fictional calibration ledger", root: root, library: library, collection: research)
        let second = try await fixture("beta.md", text: "# Calibration\n\nSynthetic readings for the trial", root: root, library: library)
        try await library.setMembership(document: first.id, collection: finance, included: true)
        try await library.setMembership(document: second.id, collection: research, included: true)

        let groups = try await library.collections()
        #expect(groups.first { $0.id == research }?.documents == [first.id, second.id])
        #expect(groups.first { $0.id == finance }?.documents == [first.id])
        let scope = SearchScope.formats(.collection(research), [.md])
        #expect(try await library.search("calibration", scope: scope).map(\.document.id) == [second.id])
        try await library.removeCollection(research)
        #expect(try await library.search("calibration", scope: scope).isEmpty)
        #expect(try await library.documents().count == 2)
    }

    @Test func archivedEvidenceIsFencedAndPurged() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try ManagedLibrary(root: root.appending(component: "library"))
        let group = try await library.saveCollection(name: "Field Notes")
        let first = try await fixture("first.txt", text: "fictional lighthouse observation", root: root, library: library, collection: group)
        let second = try await fixture("second.txt", text: "fictional harbor observation", root: root, library: library, collection: group)
        let scope = SearchScope.collection(group)
        let hits = try await library.search("observation", scope: scope)
        #expect(hits.count == 2)
        let hit = try #require(hits.first { $0.document.id == first.id })
        let turn = ChatTurn(question: "What was observed?", answer: "A lighthouse.",
                            citations: [.init(id: "S1", quote: "fictional lighthouse observation", source: hit)])
        let revision = try await library.historyRevision()
        let chat = try await library.saveTurn(turn, chat: nil, scope: scope, revision: revision, evidence: hits)
        #expect(try await library.turns(in: chat).first?.citations.first?.source.document.version == first.version)

        try await library.setMembership(document: second.id, collection: group, included: false)
        #expect(try await library.chats().first?.available == false)
        await #expect(throws: LibraryError.sourceUnavailable) { try await library.turns(in: chat) }
        try await library.setMembership(document: second.id, collection: group, included: true)
        #expect(try await library.chats().first?.available == true)

        try await library.clearHistory()
        await #expect(throws: CancellationError.self) {
            try await library.saveTurn(turn, chat: nil, scope: scope, revision: revision, evidence: hits)
        }
        let currentRevision = try await library.historyRevision()
        _ = try await library.saveTurn(turn, chat: nil, scope: scope, revision: currentRevision, evidence: hits)
        try await library.remove(second.id)
        #expect(try await library.chats().isEmpty)
    }

    @Test func clearLibraryPreservesModelsAndReferencedFiles() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(component: "watch")
        let storage = root.appending(component: "library")
        let models = storage.appending(path: "Models/e5")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: models, withIntermediateDirectories: true)
        let original = folder.appending(component: "original.txt")
        let model = models.appending(component: "fixture")
        try Data("synthetic preserved original".utf8).write(to: original)
        try Data("synthetic model placeholder".utf8).write(to: model)
        let library = try ManagedLibrary(root: storage, bookmarks: TestBookmarks())
        try await library.watch(folder, recursive: true)
        #expect(try await library.runNextJob())
        _ = try await fixture("copy.txt", text: "synthetic managed copy", root: root, library: library)
        _ = try await library.saveCollection(name: "Notes")
        try await library.clearLibrary()

        #expect(try await library.documents().isEmpty)
        #expect(try await library.jobs().isEmpty)
        #expect(try await library.watchedFolders().isEmpty)
        #expect(try await library.collections().isEmpty)
        #expect(try await library.search("synthetic").isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: storage.appending(component: "Documents").path).isEmpty)
        #expect(try String(contentsOf: original, encoding: .utf8) == "synthetic preserved original")
        #expect(FileManager.default.fileExists(atPath: model.path))
    }

    private func fixture(_ name: String, text: String, root: URL, library: ManagedLibrary,
                         collection: CollectionID? = nil) async throws -> LibraryDocument {
        let url = root.appending(component: name)
        try Data(text.utf8).write(to: url)
        let pending = try await library.enqueue(url, collection: collection)
        #expect(try await library.runNextJob())
        return pending
    }
}
