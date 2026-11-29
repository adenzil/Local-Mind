import Foundation

public struct EmbeddingDescriptor: Hashable, Sendable {
    public let fingerprint: String
    public let dimensions: Int

    public init(fingerprint: String, dimensions: Int) {
        self.fingerprint = fingerprint
        self.dimensions = dimensions
    }
}

public protocol EmbeddingProvider: Sendable {
    var descriptor: EmbeddingDescriptor { get }
    func queryVector(_ text: String) async throws -> [Float]
    func passageVectors(_ texts: [String]) async throws -> [[[Float]]]
}

public enum RetrievalMode: String, CaseIterable, Sendable {
    case keyword, semantic, hybrid
}

public struct VectorRecord: Sendable {
    public let hit: SearchHit
    public let values: [Float]

    public init(hit: SearchHit, values: [Float]) {
        self.hit = hit
        self.values = values
    }
}

public struct VectorVisibility: Sendable {
    public let revision: Int64
    public let versions: Set<UUID>
    public let passageCount: Int

    public init(revision: Int64, versions: Set<UUID>, passageCount: Int) {
        self.revision = revision
        self.versions = versions
        self.passageCount = passageCount
    }
}

public struct VectorSnapshot: Sendable {
    public let revision: Int64
    public let records: [VectorRecord]

    public init(revision: Int64, records: [VectorRecord]) {
        self.revision = revision
        self.records = records
    }
}

public protocol SearchCorpus: Sendable {
    func search(_ query: String, scope: SearchScope) async throws -> [SearchHit]
    func vectorVisibility(scope: SearchScope) async throws -> VectorVisibility
    func vectorSnapshot(for descriptor: EmbeddingDescriptor) async throws -> VectorSnapshot
    func unembeddedPassages(for descriptor: EmbeddingDescriptor, limit: Int) async throws -> [SearchHit]
    func saveEmbeddings(_ vectors: [[Float]], for hit: SearchHit, descriptor: EmbeddingDescriptor) async throws
}

public enum SemanticError: Error, Sendable {
    case invalidVector, invalidModel, invalidQuery, unstableIndex, modelUnavailable
}

public enum ExactIdentifier {
    public static func inQuery(_ input: String) -> [String] {
        input.lowercased().matches(of: #/[a-z0-9]+(?:[-_./][a-z0-9]+)+/#)
            .map { String($0.output) }
            .filter { $0.contains(where: \.isNumber) }
    }

    public static func occurs(_ identifier: String, in text: String) -> Bool {
        let escaped = NSRegularExpression.escapedPattern(for: identifier)
        let pattern = "(?<![a-z0-9])(?<![a-z0-9][-_./])" + escaped + "(?![a-z0-9]|[-_./][a-z0-9])"
        return text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }
}
