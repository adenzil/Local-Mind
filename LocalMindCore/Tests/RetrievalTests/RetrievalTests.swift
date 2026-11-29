import DocumentProcessing
import Domain
import Foundation
@testable import Retrieval
import Testing

@Suite struct RetrievalTests {
    @Test func semanticIsScopedAndCacheUpdatesAfterPublishOrMissingFile() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try ManagedLibrary(root: root)
        let search = SemanticSearch(corpus: library)
        let embedder = FixtureEmbedder(descriptor: .init(fingerprint: "synthetic-a", dimensions: 2))
        let water = try await importText("The thermometer monitors the ocean.", name: "water", root: root, library: library)
        let paper = try await importText("Calibration reference RCD-1234 is in the archive.", name: "paper", root: root, library: library)
        try await search.backfill(using: embedder)

        let semantic = try await search.search("temperature", mode: .semantic, using: embedder)
        #expect(semantic.hits.first?.document == water)
        #expect(semantic.covered == 2 && semantic.total == 2)
        let restricted = try await search.search("temperature", scope: .documents([paper.id]), mode: .semantic, using: embedder)
        #expect(restricted.hits.map(\.document.id) == [paper.id])
        #expect(restricted.covered == 1 && restricted.total == 1)
        let empty = try await search.search("temperature", scope: .documents([]), mode: .hybrid, using: embedder)
        #expect(empty.hits.isEmpty)
        let exact = try await search.search("RCD-1234", mode: .hybrid, using: embedder)
        #expect(exact.hits.first?.document == paper)
        #expect(try await library.search("RCD-123").isEmpty)

        let later = try await importText("Another ocean thermometer is measuring the harbour.", name: "later", root: root, library: library)
        let partial = try await search.search("temperature", mode: .semantic, using: embedder)
        #expect(partial.covered == 2 && partial.total == 3)
        try await search.backfill(using: embedder)
        let refreshed = try await search.search("temperature", mode: .semantic, using: embedder)
        #expect(refreshed.covered == 3 && refreshed.hits.contains { $0.document == later })

        let managed = try await library.sourceURL(for: water)
        try FileManager.default.removeItem(at: managed)
        let accessible = try await search.search("temperature", mode: .semantic, using: embedder)
        #expect(accessible.covered == 2 && accessible.total == 2)
        #expect(!accessible.hits.contains { $0.document == water })

        let differentModel = FixtureEmbedder(descriptor: .init(fingerprint: "synthetic-b", dimensions: 2))
        let modelMismatch = try await search.search("RCD-1234", mode: .semantic, using: differentModel)
        #expect(modelMismatch.usedFallback && modelMismatch.hits.first?.document == paper)
        let missing = try await search.search("RCD-1234", mode: .hybrid, using: nil)
        #expect(missing.mode == .keyword && missing.usedFallback)
    }

    @Test func tiesAndIdentifierBoundariesAreDeterministic() {
        let doc = LibraryDocument(id: DocumentID(), version: UUID(), title: "Fixture", format: .txt, digest: "synthetic")
        let one = SearchHit(id: 11, document: doc, text: "Invoice XR-1000.", location: .init(kind: .paragraph, index: 0, offset: 0, length: 16))
        let two = SearchHit(id: 12, document: doc, text: "Invoice XR-100.", location: .init(kind: .paragraph, index: 1, offset: 0, length: 15))
        #expect(reciprocalRank(lexical: [two], semantic: [one], query: "tied").map(\.id) == [11, 12])
        #expect(reciprocalRank(lexical: [one, two], semantic: [one], query: "XR-100").first?.id == 12)
        #expect(!ExactIdentifier.occurs("XR-100", in: "Reference product-XR-100-a"))
    }
}

private struct FixtureEmbedder: EmbeddingProvider {
    let descriptor: EmbeddingDescriptor

    func queryVector(_ text: String) async throws -> [Float] { [1, 0] }
    func passageVectors(_ texts: [String]) async throws -> [[[Float]]] {
        texts.map { [$0.lowercased().contains("ocean") ? [1, 0] : [0, 1]] }
    }
}

private func importText(_ text: String, name: String, root: URL, library: ManagedLibrary) async throws -> LibraryDocument {
    let file = root.appending(path: name + ".txt")
    try Data(text.utf8).write(to: file)
    let document = try await library.enqueue(file)
    #expect(try await library.runNextJob())
    return document
}
