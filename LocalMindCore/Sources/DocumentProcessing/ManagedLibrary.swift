import CryptoKit
import Darwin
import Domain
import Foundation
import PDFKit
import Persistence

public actor ManagedLibrary {
    static let maxBytes = 100 * 1024 * 1024
    let store: LibraryStore
    let files: URL
    let bookmarks: any SourceBookmarks
    private(set) var processing: DocumentID?

    public init(root: URL, bookmarks: any SourceBookmarks = ReadOnlyBookmarks()) throws {
        self.bookmarks = bookmarks
        let database = root.appending(path: "Database", directoryHint: .isDirectory)
        files = root.appending(path: "Documents", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: database, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        store = try LibraryStore(url: database.appending(path: "localmind.sqlite"))
    }

    public func enqueue(_ source: URL, collection: CollectionID? = nil) throws -> LibraryDocument {
        let (document, url) = try prepareCopy(source)
        do {
            try Task.checkCancellation()
            try store.queue(document, collection: collection)
            return document
        } catch {
            try FileManager.default.removeItem(at: url.deletingLastPathComponent())
            throw error
        }
    }

    public func existingCopy(of source: URL) throws -> LibraryDocument? {
        let started = source.startAccessingSecurityScopedResource()
        defer { if started { source.stopAccessingSecurityScopedResource() } }
        let digest = try Self.copyAndDigest(from: source, to: nil)
        let readable = try readAccess()
        return try store.documents().first { $0.storage == .imported && $0.digest == digest && readable($0) }
    }

    public func jobs() throws -> [IndexingJob] { try store.jobs() }
    public func nextJobWake() throws -> Date? { try store.nextWake() }

    public func cleanUpInterruptedCopies() throws {
        try finishFileCleanup()
        let jobs = try store.jobs()
        for job in jobs where job.state == .cancelled || (job.state == .failed && !job.canRetry) {
            if processing != job.id { try discardCopy(for: job.document) }
        }
        let known = Set(try store.entries().map(\.id)).union(jobs.map(\.id)).map { $0.rawValue.uuidString }
        let knownFolders = Set(known)
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey]
        let copies = try FileManager.default.contentsOfDirectory(at: files, includingPropertiesForKeys: Array(keys))
        for copy in copies where !knownFolders.contains(copy.lastPathComponent) && UUID(uuidString: copy.lastPathComponent) != nil {
            let values = try copy.resourceValues(forKeys: keys)
            if values.isDirectory == true, values.isSymbolicLink != true,
               let date = values.contentModificationDate, date.timeIntervalSinceNow < -86_400 {
                try FileManager.default.removeItem(at: copy)
            }
        }
    }

    public func cancelJob(_ job: IndexingJob) throws {
        try store.cancel(job.id)
        if processing != job.id { try discardCancelledCopy(for: job.document) }
    }

    public func retryJob(_ job: IndexingJob) throws {
        guard try readAccess()(job.document) else { throw LibraryError.sourceUnavailable }
        try store.retry(job.id)
    }

    @discardableResult public func runNextJob() async throws -> Bool {
        try finishFileCleanup()
        guard processing == nil, let lease = try store.claim() else { return false }
        let document = lease.job.document
        processing = document.id
        defer { processing = nil }
        do {
            guard try readAccess()(document) else { throw LibraryError.sourceUnavailable }
            let url = localURL(for: document, under: files)
            guard try Self.copyAndDigest(from: url, to: nil) == document.digest else { throw LibraryError.sourceUnavailable }
            let store = self.store
            let extracted = try await DocumentExtractor.extract(url, format: document.format) { done, total in
                try store.progress(lease, done: done, total: total)
            }
            try Task.checkCancellation()
            guard try Self.copyAndDigest(from: url, to: nil) == document.digest else { throw LibraryError.sourceUnavailable }
            guard try referenceEligibility()(document) else { throw LibraryError.sourceUnavailable }
            try store.beginCommit(lease)
            try store.publish(lease, parser: "ocr-layout-v2", excerpts: extracted.excerpts, warnings: extracted.warnings)
        } catch is CancellationError {
            try discardCancelledCopy(for: document)
            try Task.checkCancellation()
        } catch {
            let reason = (error as? LibraryError) ?? .storage
            if try store.fail(lease, error: reason, now: .now), reason != .storage {
                try discardCopy(for: document)
            }
        }
        return true
    }

    private func discardCancelledCopy(for document: LibraryDocument) throws {
        if try store.jobs().contains(where: { $0.id == document.id && $0.state == .cancelled }) {
            try discardCopy(for: document)
        }
    }

    private func discardCopy(for document: LibraryDocument) throws {
        if document.storage == .imported, try store.entries().contains(where: { $0.id == document.id }) { return }
        let path = localURL(for: document, under: files).deletingLastPathComponent()
        if FileManager.default.fileExists(atPath: path.path) { try FileManager.default.removeItem(at: path) }
    }

    public func documents() throws -> [LibraryDocument] { try store.documents() }

    public func previewText(for document: LibraryDocument) throws -> String { try store.previewText(document) }

    public func search(_ query: String, scope: SearchScope = .all) throws -> [SearchHit] {
        try store.search(query, scope: scope, readable: readAccess())
    }

    public func sourceURL(for document: LibraryDocument) throws -> URL {
        let url = localURL(for: document, under: files)
        guard try store.isCurrent(document), try readAccess()(document),
              try Self.copyAndDigest(from: url, to: nil) == document.digest else {
            throw LibraryError.sourceUnavailable
        }
        return url
    }

    public func validate(_ evidence: [SearchHit]) throws {
        for document in Set(evidence.map(\.document)) {
            _ = try sourceURL(for: document)
        }
    }

    func readAccess() throws -> @Sendable (LibraryDocument) -> Bool {
        let files = self.files
        let authorized = try referenceEligibility()
        return { document in
            guard authorized(document) else { return false }
            let url = localURL(for: document, under: files)
            guard let folder = try? url.deletingLastPathComponent().resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                  folder.isDirectory == true, folder.isSymbolicLink != true,
                  let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  values.isRegularFile == true, values.isSymbolicLink != true else { return false }
            return FileManager.default.isReadableFile(atPath: url.path)
        }
    }

    private func prepareCopy(_ source: URL) throws -> (LibraryDocument, URL) {
        guard source.isFileURL, let format = DocumentFormat(rawValue: source.pathExtension.lowercased()) else {
            throw LibraryError.unsupportedFormat
        }
        let id = DocumentID()
        let title = source.lastPathComponent
        let folder = files.appending(path: id.rawValue.uuidString, directoryHint: .isDirectory)
        let url = folder.appending(path: "original.\(format.rawValue)")
        let startedAccess = source.startAccessingSecurityScopedResource()
        defer { if startedAccess { source.stopAccessingSecurityScopedResource() } }

        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        do {
            let digest = try Self.copyAndDigest(from: source, to: url)
            return (LibraryDocument(id: id, version: UUID(), title: title, format: format, digest: digest), url)
        } catch {
            try FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    static func copyAndDigest(from source: URL, to destination: URL?) throws -> String {
        let descriptor = open(source.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { throw LibraryError.unreadable }
        let input = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? input.close() }
        var attributes = stat()
        guard fstat(descriptor, &attributes) == 0, attributes.st_mode & S_IFMT == S_IFREG else {
            throw LibraryError.unreadable
        }
        guard attributes.st_size <= maxBytes else { throw LibraryError.oversized }

        var output: FileHandle?
        if let destination {
            let outputDescriptor = open(destination.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
            guard outputDescriptor >= 0 else { throw LibraryError.storage }
            output = FileHandle(fileDescriptor: outputDescriptor, closeOnDealloc: true)
        }
        defer { try? output?.close() }

        var digest = SHA256()
        var bytes = 0
        while let block = try input.read(upToCount: 256 * 1024), !block.isEmpty {
            try Task.checkCancellation()
            bytes += block.count
            guard bytes <= maxBytes else { throw LibraryError.oversized }
            try output?.write(contentsOf: block)
            digest.update(data: block)
        }
        var final = stat()
        guard fstat(descriptor, &final) == 0, bytes == attributes.st_size, final.st_size == attributes.st_size,
              final.st_mtimespec.tv_sec == attributes.st_mtimespec.tv_sec,
              final.st_mtimespec.tv_nsec == attributes.st_mtimespec.tv_nsec else { throw LibraryError.unreadable }
        try output?.synchronize()
        return digest.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

func localURL(for document: LibraryDocument, under root: URL) -> URL {
    let folder = document.storage == .reference ? referenceVersionFolder(id: document.id, version: document.version, under: root) :
        root.appending(path: document.id.rawValue.uuidString, directoryHint: .isDirectory)
    return folder.appending(path: "original.\(document.format.rawValue)")
}

extension ManagedLibrary: SearchCorpus {
    public func vectorVisibility(scope: SearchScope) throws -> VectorVisibility {
        try store.vectorVisibility(scope: scope, readable: readAccess())
    }

    public func vectorSnapshot(for descriptor: EmbeddingDescriptor) throws -> VectorSnapshot {
        try store.vectorSnapshot(for: descriptor)
    }

    public func unembeddedPassages(for descriptor: EmbeddingDescriptor, limit: Int) throws -> [SearchHit] {
        try store.unembeddedPassages(for: descriptor, limit: limit, readable: readAccess())
    }

    public func saveEmbeddings(_ vectors: [[Float]], for hit: SearchHit, descriptor: EmbeddingDescriptor) throws {
        guard try readAccess()(hit.document) else { return }
        try store.saveEmbeddings(vectors, for: hit, descriptor: descriptor)
    }
}
