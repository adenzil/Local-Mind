import Domain
import Foundation
import MLX
import MLXEmbedders
import MLXLMCommon

public actor E5Embedder: EmbeddingProvider {
    public nonisolated let descriptor = E5Assets.descriptor
    private let model: EmbedderModelContainer

    private init(model: EmbedderModelContainer) { self.model = model }

    public static func load(from directory: URL) async throws -> E5Embedder {
        try await E5Assets.verify(directory)
        let model = try await EmbedderModelFactory.shared.loadContainer(from: directory, using: E5TokenizerLoader())
        let provider = E5Embedder(model: model)
        let check = try await provider.queryVector("local model readiness")
        guard check.count == provider.descriptor.dimensions, check.allSatisfy(\.isFinite) else {
            throw SemanticError.invalidModel
        }
        return provider
    }

    public func queryVector(_ text: String) async throws -> [Float] {
        guard text.utf8.count <= 16_000 else { throw SemanticError.invalidQuery }
        return try await model.perform { context in
            let tokens = Self.tokens(text, prefix: "query: ", tokenizer: context.tokenizer)
            guard tokens.count <= 450 else { throw SemanticError.invalidQuery }
            guard let vector = try Self.embed([tokens], context: context).first else { throw SemanticError.invalidVector }
            return vector
        }
    }

    public func passageVectors(_ texts: [String]) async throws -> [[[Float]]] {
        try await model.perform { context in
            var inputs: [[Int32]] = []
            var counts: [Int] = []
            for text in texts {
                try Task.checkCancellation()
                let slices = try Self.windows(text, tokenizer: context.tokenizer)
                counts.append(slices.count)
                inputs.append(contentsOf: slices)
            }
            var vectors: [[Float]] = []
            for offset in stride(from: 0, to: inputs.count, by: 8) {
                try Task.checkCancellation()
                vectors += try Self.embed(Array(inputs[offset..<min(offset + 8, inputs.count)]), context: context)
            }
            var offset = 0
            return counts.map { count in
                defer { offset += count }
                return Array(vectors[offset..<(offset + count)])
            }
        }
    }

    private static func embed(_ inputs: [[Int32]], context: EmbedderModelContext) throws -> [[Float]] {
        try Task.checkCancellation()
        guard let longest = inputs.map(\.count).max(), longest > 0, longest <= 450 else { throw SemanticError.invalidVector }
        let padded = stacked(inputs.map { MLXArray($0 + Array(repeating: 1, count: longest - $0.count)) })
        let mask = stacked(inputs.map { ids in MLXArray((0..<longest).map { $0 < ids.count }) })
        let output = context.model(padded, positionIds: nil, tokenTypeIds: MLXArray.zeros(like: padded), attentionMask: mask)
        let pooled = Pooling(strategy: .mean)(output, mask: mask.asType(.float32), normalize: true)
        eval(pooled)
        guard pooled.shape == [inputs.count, E5Assets.descriptor.dimensions] else { throw SemanticError.invalidVector }
        try Task.checkCancellation()
        return (0..<inputs.count).map { pooled[$0].asArray(Float.self) }
    }

    private static func tokens(_ text: String, prefix: String, tokenizer: any Tokenizer) -> [Int32] {
        tokenizer.encode(text: prefix + text, addSpecialTokens: true).map(Int32.init)
    }

    private static func windows(_ text: String, tokenizer: any Tokenizer) throws -> [[Int32]] {
        let prefix = "passage: "
        let complete = tokens(text, prefix: prefix, tokenizer: tokenizer)
        if complete.count <= 450 { return [complete] }

        let characters = Array(text)
        var windows: [[Int32]] = []
        var start = 0
        while start < characters.count {
            try Task.checkCancellation()
            let end = boundary(in: characters, start: start, tokenizer: tokenizer)
            guard end > start else { throw SemanticError.invalidVector }
            let encoded = tokens(String(characters[start..<end]), prefix: prefix, tokenizer: tokenizer)
            guard encoded.count <= 450 else { throw SemanticError.invalidVector }
            windows.append(encoded)
            if end == characters.count { break }

            var overlap = end - 1
            while overlap > start + 1,
                  tokens(String(characters[overlap..<end]), prefix: prefix, tokenizer: tokenizer).count < 54 {
                overlap -= 1
            }
            start = overlap
        }
        return windows
    }

    private static func boundary(in characters: [Character], start: Int, tokenizer: any Tokenizer) -> Int {
        var lower = start
        var upper = characters.count
        while lower < upper {
            let middle = (lower + upper + 1) / 2
            let count = tokens(String(characters[start..<middle]), prefix: "passage: ", tokenizer: tokenizer).count
            if count <= 350 { lower = middle } else { upper = middle - 1 }
        }
        guard lower < characters.count, lower > start else { return lower }
        let boundaryStart = max(start + 1, lower - 64)
        if let boundary = characters[boundaryStart..<lower].lastIndex(where: \.isWhitespace) { return boundary + 1 }
        return lower
    }
}
