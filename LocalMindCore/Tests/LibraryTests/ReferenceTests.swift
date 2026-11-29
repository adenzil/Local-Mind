import DocumentProcessing
import Domain
import Foundation
import Persistence
import Testing

@Suite struct ReferenceTests {
    @Test func referenceEditsHideOldPassagesAndFenceSourcePreview() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let original = root.appending(component: "original.txt")
        try Data("original albatross".utf8).write(to: original)
        let storage = root.appending(component: "library")
        let library = try ManagedLibrary(root: storage, bookmarks: TestBookmarks())
        let id = try await library.reference(original)
        #expect(try await library.search("albatross").isEmpty)
        #expect(try await library.runNextJob())
        let old = try #require(try await library.search("albatross").first)
        #expect(old.document.id == id && old.document.storage == .reference)
        let preview = try await library.sourceURL(for: old.document)
        #expect(preview != original)

        try Data("updated osprey".utf8).write(to: original, options: .atomic)
        #expect(try await library.search("albatross").isEmpty)
        let restarted = try ManagedLibrary(root: storage, bookmarks: TestBookmarks())
        try await restarted.reconcileReferences()
        #expect(try await restarted.entries().first?.status == .stale)
        #expect(try await restarted.search("osprey").isEmpty)
        #expect(try await restarted.runNextJob())
        let revised = try #require(try await restarted.search("osprey").first)
        #expect(revised.document.id == id && revised.document.version != old.document.version)
        await #expect(throws: LibraryError.sourceUnavailable) { try await restarted.sourceURL(for: old.document) }
        #expect(try await restarted.search("albatross").isEmpty)

        try await restarted.remove(id)
        #expect(try await restarted.search("osprey").isEmpty)
        #expect(try String(contentsOf: original, encoding: .utf8) == "updated osprey")
    }

    @Test func folderRenameRecoveryExclusionsAndSymlinkContainment() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(component: "watch")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let file = folder.appending(component: "first.txt")
        let other = root.appending(component: "private.txt")
        try Data("fictional cormorant".utf8).write(to: file)
        try Data("outsideagreen".utf8).write(to: other)
        try FileManager.default.createSymbolicLink(at: folder.appending(component: "symlink.txt"), withDestinationURL: other)
        try Data("hiddenpurple".utf8).write(to: folder.appending(component: ".hidden.txt"))
        let sub = folder.appending(component: "nested")
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: false)
        try Data("insideblue".utf8).write(to: sub.appending(component: "nested.txt"))

        let library = try ManagedLibrary(root: root.appending(component: "library"), bookmarks: TestBookmarks())
        #expect(try await library.previewFolder(folder, recursive: false) == 1)
        #expect(try await library.previewFolder(folder, recursive: true) == 2)
        try await library.watch(folder, recursive: false)
        #expect(try await library.runNextJob())
        let before = try #require(try await library.search("cormorant").first)
        #expect(try await library.search("outsideagreen hiddenpurple insideblue").isEmpty)

        let renamed = folder.appending(component: "second.txt")
        try FileManager.default.moveItem(at: file, to: renamed)
        #expect(try await library.search("cormorant").isEmpty)
        try await library.reconcileReferences()
        let after = try #require(try await library.search("cormorant").first)
        #expect(after.document.id == before.document.id)
        #expect(after.document.title == "second.txt")
        #expect(after.document.version == before.document.version)

        let watch = try #require(try await library.watchedFolders().first)
        try await library.remove(after.document.id)
        try await library.reconcileReferences()
        #expect(try await library.entries().isEmpty)
        try FileManager.default.moveItem(at: renamed, to: file)
        try await library.reconcileReferences()
        #expect(try await library.entries().isEmpty)
        try await library.restoreExcludedFiles(in: watch.id)
        #expect(try await library.runNextJob())
        #expect(try await library.search("cormorant").count == 1)

        try FileManager.default.removeItem(at: file)
        try await library.reconcileReferences()
        #expect(try await library.entries().first?.status == .missing)
        #expect(try await library.search("cormorant").isEmpty)
    }

    @Test func unreachableFolderExcludesResultsAndRecoversWithoutDuplicating() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(component: "watch")
        let unplugged = root.appending(component: "disconnected")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        try Data("night heron".utf8).write(to: folder.appending(component: "source.txt"))
        let library = try ManagedLibrary(root: root.appending(component: "library"), bookmarks: TestBookmarks())
        try await library.watch(folder, recursive: true)
        #expect(try await library.runNextJob())
        let prior = try #require(try await library.entries().first)
        try FileManager.default.moveItem(at: folder, to: unplugged)
        #expect(try await library.search("heron").isEmpty)
        try await library.reconcileReferences()
        #expect(try await library.entries().first?.status == .unavailable)
        try FileManager.default.moveItem(at: unplugged, to: folder)
        try await library.reconcileReferences()
        let restored = try #require(try await library.search("heron").first)
        #expect(restored.document.id == prior.id)
        #expect(try await library.entries().count == 1)
    }

    @Test func removingAReferenceFencesAnExistingIndexLease() throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try LibraryStore(url: root.appending(component: "lease.sqlite"))
        let id = DocumentID()
        let source = ReferenceSource(id: id, folderID: nil, bookmark: Data("synthetic".utf8),
                                     path: "/synthetic", identity: "example", stamp: "before")
        let version = LibraryDocument(id: id, version: UUID(), title: "Reference", format: .txt, digest: "synthetic", storage: .reference)
        try store.stageReference(source, candidate: version)
        let lease = try #require(try store.claim())
        try store.beginCommit(lease)
        try store.removeDocument(id)
        let excerpt = SourceExcerpt(text: "deleted", location: .init(kind: .paragraph, index: 0, offset: 0, length: 7))
        #expect(throws: CancellationError.self) { try store.publish(lease, parser: "test", excerpts: [excerpt], warnings: 0) }
        #expect(try store.entries().isEmpty)
        #expect(try store.jobs().isEmpty)
        #expect(try store.cleanupPending().contains { $0.id == id })
    }
}

struct TestBookmarks: SourceBookmarks {
    func make(for url: URL) throws -> Data { Data(url.path.utf8) }

    func open(_ bookmark: Data) throws -> BookmarkAccess {
        let url = URL(fileURLWithPath: String(decoding: bookmark, as: UTF8.self))
        guard FileManager.default.fileExists(atPath: url.path) else { throw LibraryError.sourceUnavailable }
        return BookmarkAccess(url: url, stop: {})
    }
}
