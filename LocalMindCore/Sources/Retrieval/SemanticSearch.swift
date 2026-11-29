import Accelerate
import Domain
import Foundation

public struct RetrievalResult: Sendable {
    public let hits: [SearchHit]
    public let mode: RetrievalMode
    public let covered: Int
    public let total: Int
    public let usedFallback: Bool
}

public actor SemanticSearch {
    private let corpus: any SearchCorpus
    private var cached: (descriptor: EmbeddingDescriptor, snapshot: VectorSnapshot)?

    public init(corpus: any SearchCorpus) { self.corpus = corpus }

    public func unload() { cached = nil }

    public func search(_ query: String, scope: SearchScope = .all, mode: RetrievalMode, using provider: (any EmbeddingProvider)?) async throws -> RetrievalResult {
        let keyword = mode == .semantic && provider != nil ? [] : try await corpus.search(query, scope: scope)
        let fallback = RetrievalResult(hits: keyword, mode: .keyword, covered: 0, total: 0, usedFallback: mode != .keyword)
        guard mode != .keyword, let provider else { return fallback }

        do {
            let descriptor = provider.descriptor
            var visibility = try await corpus.vectorVisibility(scope: scope)
            let vector = try await provider.queryVector(query)
            try Task.checkCancellation()
            guard vector.count == descriptor.dimensions, vector.allSatisfy(\.isFinite),
                  abs(vDSP.dot(vector, vector) - 1) < 0.005 else { throw SemanticError.invalidVector }

            for _ in 0..<2 {
                let snapshot: VectorSnapshot
                if let cached, cached.descriptor == descriptor, cached.snapshot.revision == visibility.revision {
                    snapshot = cached.snapshot
                } else {
                    snapshot = try await corpus.vectorSnapshot(for: descriptor)
                    cached = (descriptor, snapshot)
                }
                visibility = try await corpus.vectorVisibility(scope: scope)
                guard snapshot.revision == visibility.revision else { continue }
                let (semantic, covered) = rank(vector, candidates: snapshot.records, eligible: visibility)
                let marked = covered == 0
                let hits: [SearchHit]
                if marked {
                    hits = mode == .hybrid ? keyword : try await corpus.search(query, scope: scope)
                } else if mode == .hybrid {
                    // A fresh lexical read after vector inference observes imports made during the model call.
                    let currentKeyword = try await corpus.search(query, scope: scope)
                    hits = reciprocalRank(lexical: currentKeyword.filter { visibility.versions.contains($0.document.version) },
                                          semantic: semantic, query: query)
                } else {
                    hits = semantic
                }
                return RetrievalResult(hits: hits, mode: marked ? .keyword : mode, covered: covered,
                                       total: visibility.passageCount, usedFallback: marked)
            }
            throw SemanticError.unstableIndex
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try Task.checkCancellation()
            return RetrievalResult(hits: try await corpus.search(query, scope: scope), mode: .keyword,
                                   covered: 0, total: 0, usedFallback: true)
        }
    }

    public func backfill(using provider: any EmbeddingProvider) async throws {
        let descriptor = provider.descriptor
        while true {
            try Task.checkCancellation()
            let batch = try await corpus.unembeddedPassages(for: descriptor, limit: 8)
            guard !batch.isEmpty else { return }
            let texts = batch.map { hit in
                if let heading = hit.location.heading, !hit.text.hasPrefix(heading) {
                    return heading + "\n" + hit.text
                }
                return hit.text
            }
            let embedded = try await provider.passageVectors(texts)
            guard embedded.count == batch.count else { throw SemanticError.invalidVector }
            for (hit, vectors) in zip(batch, embedded) {
                try Task.checkCancellation()
                try await corpus.saveEmbeddings(vectors, for: hit, descriptor: descriptor)
            }
        }
    }
}

private func rank(_ query: [Float], candidates: [VectorRecord], eligible: VectorVisibility) -> ([SearchHit], Int) {
    var best: [Int64: (SearchHit, Float)] = [:]
    for record in candidates where eligible.versions.contains(record.hit.document.version) {
        guard record.values.count == query.count else { continue }
        let score = vDSP.dot(query, record.values)
        guard score.isFinite else { continue }
        if score > (best[record.hit.id]?.1 ?? -.infinity) { best[record.hit.id] = (record.hit, score) }
    }
    let hits = best.values.sorted { left, right in
        left.1 == right.1 ? left.0.id < right.0.id : left.1 > right.1
    }.prefix(20).map(\.0)
    return (hits, best.count)
}

func reciprocalRank(lexical: [SearchHit], semantic: [SearchHit], query: String) -> [SearchHit] {
    let identifiers = ExactIdentifier.inQuery(query)
    var scores: [Int64: (hit: SearchHit, score: Double, exact: Bool)] = [:]
    for ranking in [lexical, semantic] {
        for (index, hit) in ranking.enumerated() {
            let exact = identifiers.contains { ExactIdentifier.occurs($0, in: hit.text) }
            scores[hit.id] = (hit, (scores[hit.id]?.score ?? 0) + 1 / Double(index + 61), exact)
        }
    }
    return scores.values.sorted {
        if $0.exact != $1.exact { return $0.exact }
        if $0.score != $1.score { return $0.score > $1.score }
        return $0.hit.id < $1.hit.id
    }.prefix(20).map(\.hit)
}
