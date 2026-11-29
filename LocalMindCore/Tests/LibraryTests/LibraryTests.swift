import DocumentProcessing
import Domain
import Foundation
import Testing
@testable import AnswerGeneration

@Suite struct LibraryTests {
    @Test func pdfImportSurvivesReopenAndFindsSourcePage() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = try #require(Bundle.module.url(forResource: "north-harbour", withExtension: "pdf", subdirectory: "Fixtures"))
        let library = try ManagedLibrary(root: root)
        let imported = try await library.importFile(fixture)

        let reopened = try ManagedLibrary(root: root)
        #expect(try await reopened.documents() == [imported])
        let matches = try await reopened.search("INV-2026-00429")
        let match = try #require(matches.first)
        #expect(matches.count == 1)
        #expect(match.location.kind == .page)
        #expect(match.location.index == 1)
        #expect(match.text.contains("12.4 degrees Celsius"))
        #expect(try await reopened.sourceURL(for: match.document) != fixture)
        #expect(try await reopened.search("\"reference sensor\"").count == 1)
        #expect(try await reopened.search("\"reference harbour\"").isEmpty)
        #expect(try await reopened.search("INV 2026 00429 OR *").count == 1)
        #expect(try await reopened.search("INV-2026-00429", scope: .documents([])).isEmpty)
        #expect(try await reopened.search("INV-2026-00429", scope: .documents([imported.id])).count == 1)
        let managedURL = try await reopened.sourceURL(for: imported)
        try FileManager.default.removeItem(at: managedURL)
        #expect(try await reopened.search("INV-2026-00429").isEmpty)
        await #expect(throws: LibraryError.sourceUnavailable) {
            try await reopened.sourceURL(for: imported)
        }
    }

    @Test func duplicateAndUnreadableImportDoNotPublish() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let text = root.appending(path: "synthetic.txt")
        try Data("Fictional tide readings.\nNächte im November.".utf8).write(to: text)
        let broken = root.appending(path: "broken.pdf")
        try Data("not a PDF".utf8).write(to: broken)
        let library = try ManagedLibrary(root: root)
        let document = try await library.importFile(text)
        await #expect(throws: LibraryError.duplicate) { try await library.importFile(text) }
        await #expect(throws: LibraryError.invalidPDF) { try await library.importFile(broken) }
        #expect(try await library.documents() == [document])
        #expect(try await library.search("November").first?.location.index == 1)
        #expect(try String(contentsOf: text, encoding: .utf8).contains("Fictional"))
    }

    @Test func checksCitationIDsQuotesAndConflicts() throws {
        let document = LibraryDocument(id: DocumentID(), version: UUID(), title: "Synthetic", format: .pdf, digest: "")
        let hit = SearchHit(id: 1, document: document, text: "The sensor recorded 12.4 degrees.",
                            location: SourceLocation(kind: .page, index: 0, offset: 0, length: 33))
        let citation = GuidedCitation(sourceID: "S1", quote: "recorded 12.4 degrees")
        let valid = GuidedAnswer(status: .answered, text: "It recorded 12.4 degrees. [S1]", citations: [citation])
        guard case .answered(_, let citations)? = DocumentAnswerer.validate(valid, evidence: [hit]) else {
            Issue.record("Expected a validated answer")
            return
        }
        #expect(citations.map(\.hit.id) == [1])
        let wrongQuote = GuidedAnswer(status: .answered, text: valid.text, citations: [.init(sourceID: "S1", quote: "13 degrees")])
        #expect(DocumentAnswerer.validate(wrongQuote, evidence: [hit]) == nil)
        let wrongID = GuidedAnswer(status: .answered, text: "[S2]", citations: [citation])
        #expect(DocumentAnswerer.validate(wrongID, evidence: [hit]) == nil)
        let conflict = GuidedAnswer(status: .conflictingEvidence, text: valid.text, citations: [citation])
        #expect(DocumentAnswerer.validate(conflict, evidence: [hit]) == nil)
    }

    @Test func cancelledImportLeavesNoDocuments() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "synthetic.txt")
        try Data("Borealis safety buoy.".utf8).write(to: file)
        let library = try ManagedLibrary(root: root)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await library.importFile(file)
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(try await library.documents().isEmpty)
        #expect(try await library.search("Borealis").isEmpty)
    }
}

func makeTemporaryDirectory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    return directory
}

extension ManagedLibrary {
    func importFile(_ url: URL) async throws -> LibraryDocument {
        let document = try enqueue(url)
        _ = try await runNextJob()
        let job = try #require(try jobs().first { $0.id == document.id })
        if let error = job.error { throw error }
        #expect(job.state == .completed)
        return document
    }
}
