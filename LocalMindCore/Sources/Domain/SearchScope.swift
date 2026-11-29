import Foundation

public struct DocumentID: Hashable, Codable, Sendable {
    public let rawValue: UUID

    public init(_ rawValue: UUID = UUID()) {
        self.rawValue = rawValue
    }
}

public struct CollectionID: Hashable, Codable, Sendable {
    public let rawValue: UUID

    public init(_ rawValue: UUID = UUID()) {
        self.rawValue = rawValue
    }
}

public indirect enum SearchScope: Hashable, Codable, Sendable {
    case all
    case collection(CollectionID)
    case documents(Set<DocumentID>)
    case formats(SearchScope, Set<DocumentFormat>)

    public func includes(_ document: DocumentID, in collections: Set<CollectionID>) -> Bool {
        switch self {
        case .all:
            true
        case .collection(let collection):
            collections.contains(collection)
        case .documents(let documents):
            documents.contains(document)
        case .formats(let scope, _):
            scope.includes(document, in: collections)
        }
    }
}
