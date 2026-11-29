import Darwin
import Domain
import Foundation

public protocol SourceBookmarks: Sendable {
    func make(for url: URL) throws -> Data
    func open(_ bookmark: Data) throws -> BookmarkAccess
}

public final class BookmarkAccess: Sendable {
    public let url: URL
    let refreshed: Data?
    private let stop: @Sendable () -> Void

    public init(url: URL, refreshed: Data? = nil, stop: @escaping @Sendable () -> Void) {
        self.url = url
        self.refreshed = refreshed
        self.stop = stop
    }

    deinit { stop() }
}

public struct ReadOnlyBookmarks: SourceBookmarks {
    public init() {}

    public func make(for url: URL) throws -> Data {
        guard url.isFileURL else { throw LibraryError.authorization }
        let started = url.startAccessingSecurityScopedResource()
        defer { if started { url.stopAccessingSecurityScopedResource() } }
        do { return try Self.securedData(url) }
        catch { throw LibraryError.authorization }
    }

    public func open(_ bookmark: Data) throws -> BookmarkAccess {
        var stale = false
        let url: URL
        do {
            url = try URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI, .withoutMounting],
                          relativeTo: nil, bookmarkDataIsStale: &stale)
        } catch {
            let error = error as NSError
            if error.domain == NSCocoaErrorDomain && [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(error.code) {
                throw LibraryError.sourceUnavailable
            }
            throw LibraryError.authorization
        }
        guard url.startAccessingSecurityScopedResource() else { throw LibraryError.authorization }
        do {
            let refresh = stale ? try Self.securedData(url) : nil
            return BookmarkAccess(url: url, refreshed: refresh) { url.stopAccessingSecurityScopedResource() }
        } catch {
            url.stopAccessingSecurityScopedResource()
            throw LibraryError.authorization
        }
    }

    private static func securedData(_ url: URL) throws -> Data {
        try url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                             includingResourceValuesForKeys: nil, relativeTo: nil)
    }
}

struct SourceStamp: Equatable, Sendable {
    let identity: String
    let revision: String

    init(_ url: URL) throws {
        var value = stat()
        guard Darwin.lstat(url.path, &value) == 0 else {
            throw errno == ENOENT || errno == ENOTDIR ? LibraryError.sourceUnavailable : LibraryError.authorization
        }
        guard value.st_mode & S_IFMT == S_IFREG, Darwin.access(url.path, R_OK) == 0 else {
            throw LibraryError.authorization
        }
        identity = "\(value.st_dev):\(value.st_ino):\(value.st_birthtimespec.tv_sec):\(value.st_birthtimespec.tv_nsec)"
        revision = "\(identity):\(value.st_size):\(value.st_mtimespec.tv_sec):\(value.st_mtimespec.tv_nsec):\(value.st_ctimespec.tv_sec):\(value.st_ctimespec.tv_nsec)"
    }
}

func containedFile(_ relative: String, in directory: URL) throws -> URL {
    let components = relative.split(separator: "/", omittingEmptySubsequences: false)
    guard !components.isEmpty, components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
        throw LibraryError.authorization
    }
    let root = try canonicalFileURL(directory)
    let candidate = components.reduce(root) { $0.appending(component: String($1)) }
    guard try canonicalFileURL(candidate).path == candidate.path else {
        throw LibraryError.authorization
    }
    return candidate
}

func canonicalFileURL(_ url: URL) throws -> URL {
    guard let path = realpath(url.path, nil) else {
        throw errno == ENOENT || errno == ENOTDIR ? LibraryError.sourceUnavailable : LibraryError.authorization
    }
    defer { free(path) }
    return URL(fileURLWithPath: String(cString: path))
}
