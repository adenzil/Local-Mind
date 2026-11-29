import CryptoKit
import Domain
import Foundation

public enum E5Assets {
    public static let modelID = "intfloat/multilingual-e5-small"
    public static let revision = "0a68dcd3dad5b4962a78daa930087728292b241d"
    public static let descriptor = EmbeddingDescriptor(
        fingerprint: "\(modelID)@\(revision)/xlm-roberta-query-passage-masked-mean-l2-v1",
        dimensions: 384
    )

    private static let manifest: [(path: String, size: Int, hash: String)] = [
        ("config.json", 655, "69137736cab8b8903a07fe8afaafdda25aac55415a12a55d1bffa9f581abf959"),
        ("tokenizer.json", 17_082_730, "0b44a9d7b51c3c62626640cda0e2c2f70fdacdc25bbbd68038369d14ebdf4c39"),
        ("tokenizer_config.json", 443, "a1d6bc8734a6f635dc158508bef000f8e2e5a759c7d92f984b2c86e5ff53425b"),
        ("special_tokens_map.json", 167, "d05497f1da52c5e09554c0cd874037a083e1dc1b9cfd48034d1c717f1afc07a7"),
        ("1_Pooling/config.json", 200, "987f7a67a38fa564c849bb5d277c52ab9088a84368fc0be31a354125aebb12a0"),
        ("model.safetensors", 470_641_600, "1a55775f53449dac10a2bcbc312469fac40b96d53198c407081a831f81c98477"),
    ]

    @concurrent public static func install(from source: URL, at destination: URL) async throws {
        let accessing = source.startAccessingSecurityScopedResource()
        defer { if accessing { source.stopAccessingSecurityScopedResource() } }

        let manager = FileManager.default
        let parent = destination.deletingLastPathComponent()
        try manager.createDirectory(at: parent, withIntermediateDirectories: true)
        let stage = parent.appending(path: ".staging-" + UUID().uuidString, directoryHint: .isDirectory)
        defer { try? manager.removeItem(at: stage) }
        try manager.createDirectory(at: stage.appending(path: "1_Pooling"), withIntermediateDirectories: true)

        for entry in manifest {
            try Task.checkCancellation()
            let file = source.appending(path: entry.path)
            try validateEntry(file, root: source, expectedSize: entry.size)
            let copy = stage.appending(path: entry.path)
            try manager.copyItem(at: file, to: copy)
            try validateEntry(copy, root: stage, expectedSize: entry.size)
            guard try sha256(copy, expectedSize: entry.size) == entry.hash else { throw SemanticError.invalidModel }
        }
        try Task.checkCancellation()
        if manager.fileExists(atPath: destination.path) {
            _ = try manager.replaceItemAt(destination, withItemAt: stage)
        } else {
            try manager.moveItem(at: stage, to: destination)
        }
    }

    @concurrent static func verify(_ root: URL) async throws {
        for entry in manifest {
            let file = root.appending(path: entry.path)
            try validateEntry(file, root: root, expectedSize: entry.size)
            guard try sha256(file, expectedSize: entry.size) == entry.hash else { throw SemanticError.invalidModel }
        }

        // MLX loads all safetensors in the model directory, so reject extras.
        guard try Set(FileManager.default.contentsOfDirectory(atPath: root.path)) ==
                Set(["config.json", "tokenizer.json", "tokenizer_config.json", "special_tokens_map.json",
                     "1_Pooling", "model.safetensors"]),
              try FileManager.default.contentsOfDirectory(atPath: root.appending(path: "1_Pooling").path) == ["config.json"] else {
            throw SemanticError.invalidModel
        }
    }

    private static func validateEntry(_ file: URL, root: URL, expectedSize: Int) throws {
        let rootValues = try root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        let parent = try file.deletingLastPathComponent().resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard rootValues.isDirectory == true, rootValues.isSymbolicLink != true,
              parent.isDirectory == true, parent.isSymbolicLink != true,
              values.isRegularFile == true, values.isSymbolicLink != true, values.fileSize == expectedSize else {
            throw SemanticError.invalidModel
        }
    }

    private static func sha256(_ file: URL, expectedSize: Int) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        var count = 0
        while let block = try handle.read(upToCount: 512 * 1024), !block.isEmpty {
            try Task.checkCancellation()
            count += block.count
            guard count <= expectedSize else { throw SemanticError.invalidModel }
            hasher.update(data: block)
        }
        guard count == expectedSize else { throw SemanticError.invalidModel }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
