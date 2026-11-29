import Foundation

public struct LibraryCollection: Identifiable, Sendable, Hashable {
    public let id: CollectionID
    public let name: String
    public let documents: Set<DocumentID>

    public init(id: CollectionID, name: String, documents: Set<DocumentID>) {
        self.id = id
        self.name = name
        self.documents = documents
    }
}

public struct CitationSnapshot: Codable, Sendable, Identifiable {
    public let id: String
    public let quote: String
    public let source: SearchHit

    public init(id: String, quote: String, source: SearchHit) {
        self.id = id
        self.quote = quote
        self.source = source
    }
}

public struct ChatSummary: Identifiable, Sendable {
    public let id: UUID
    public let title: String
    public let scope: SearchScope
    public let available: Bool

    public init(id: UUID, title: String, scope: SearchScope, available: Bool) {
        self.id = id
        self.title = title
        self.scope = scope
        self.available = available
    }
}

public struct ChatTurn: Identifiable, Sendable {
    public let id: UUID
    public let question: String
    public let answer: String
    public let citations: [CitationSnapshot]

    public init(id: UUID = UUID(), question: String, answer: String, citations: [CitationSnapshot]) {
        self.id = id
        self.question = question
        self.answer = answer
        self.citations = citations
    }
}
