import Foundation

public struct LibraryEntry: Identifiable, Sendable, Hashable {
    public enum Status: String, Sendable {
        case pending, ready, stale, missing, unavailable, failed
    }

    public let document: LibraryDocument
    public let status: Status
    public let folderID: UUID?
    public let added: Date?

    public var id: DocumentID { document.id }

    public init(document: LibraryDocument, status: Status, folderID: UUID?, added: Date? = nil) {
        self.document = document
        self.status = status
        self.folderID = folderID
        self.added = added
    }
}

public struct WatchedFolder: Identifiable, Sendable, Hashable {
    public let id: UUID
    public let title: String
    public let recursive: Bool
    public let available: Bool

    public init(id: UUID, title: String, recursive: Bool, available: Bool) {
        self.id = id
        self.title = title
        self.recursive = recursive
        self.available = available
    }
}
