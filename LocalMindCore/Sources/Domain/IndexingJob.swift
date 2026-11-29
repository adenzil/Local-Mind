import Foundation

public struct IndexingJob: Sendable, Identifiable {
    public enum State: String, Sendable {
        case pending, extracting, committing, retryWaiting, completed, failed, cancelled
    }

    public let document: LibraryDocument
    public let state: State
    public let attempts: Int
    public let completedUnits: Int
    public let totalUnits: Int
    public let warnings: Int
    public let error: LibraryError?

    public var id: DocumentID { document.id }

    public var canCancel: Bool {
        switch state {
        case .pending, .extracting, .committing, .retryWaiting: true
        default: false
        }
    }

    public var canRetry: Bool { state == .failed && error == .storage }

    public init(document: LibraryDocument, state: State, attempts: Int, completedUnits: Int,
                totalUnits: Int, warnings: Int, error: LibraryError?) {
        self.document = document
        self.state = state
        self.attempts = attempts
        self.completedUnits = completedUnits
        self.totalUnits = totalUnits
        self.warnings = warnings
        self.error = error
    }
}
