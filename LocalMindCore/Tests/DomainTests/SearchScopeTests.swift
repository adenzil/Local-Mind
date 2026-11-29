import Domain
import Foundation
import Testing

@Suite struct SearchScopeTests {
    private let first = DocumentID(UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1)))
    private let second = DocumentID(UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2)))
    private let research = CollectionID(UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 3)))

    @Test func allIncludesDocumentsWithoutCollections() {
        #expect(SearchScope.all.includes(first, in: []))
    }

    @Test func collectionRequiresMembership() {
        let scope = SearchScope.collection(research)
        #expect(scope.includes(first, in: [research]))
        #expect(!scope.includes(first, in: []))
    }

    @Test func explicitSelectionRequiresDocumentID() {
        let scope = SearchScope.documents([first])
        #expect(scope.includes(first, in: []))
        #expect(!scope.includes(second, in: [research]))
        #expect(!SearchScope.documents([]).includes(first, in: [research]))
    }

    @Test func syntheticPassageIsPackagedAsUTF8() throws {
        let url = try #require(Bundle.module.url(forResource: "field-notes", withExtension: "txt", subdirectory: "Fixtures"))
        let passage = try String(contentsOf: url, encoding: .utf8)
        #expect(passage.contains("LM-FIXTURE-001"))
        #expect(passage.contains("Die nächste Messung ist am Dienstag."))
    }
}
