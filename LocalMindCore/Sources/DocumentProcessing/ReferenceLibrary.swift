import Domain
import Foundation
import Persistence

extension ManagedLibrary {
    public func entries() throws -> [LibraryEntry] { try store.entries() }
    public func watchedFolders() throws -> [WatchedFolder] { try store.folders().map(\.folder) }

    public func reference(_ url: URL, replacing id: DocumentID? = nil, collection: CollectionID? = nil) throws -> DocumentID {
        let bookmark = try bookmarks.make(for: url)
        let access = try bookmarks.open(bookmark)
        let stamp = try SourceStamp(access.url)
        let matches = try store.references().filter { $0.folderID == nil }
        let previous = id.flatMap { id in matches.first { $0.id == id } }
        if id != nil && previous == nil { throw LibraryError.authorization }
        if previous == nil, matches.contains(where: { $0.path == access.url.path && $0.identity == stamp.identity }) {
            throw LibraryError.duplicate
        }
        let key = previous?.id ?? DocumentID()
        let record = ReferenceSource(id: key, folderID: nil, bookmark: access.refreshed ?? bookmark, path: access.url.path,
                                     identity: stamp.identity, stamp: stamp.revision)
        let entry = try store.entries().first { $0.id == key }
        try withExtendedLifetime(access) {
            try stage(record, url: access.url, stamp: stamp, previous: entry, collection: collection)
        }
        return key
    }

    public func previewFolder(_ url: URL, recursive: Bool) throws -> Int {
        let bookmark = try bookmarks.make(for: url)
        let access = try bookmarks.open(bookmark)
        return try withExtendedLifetime(access) { try scan(access.url, recursive: recursive).files.count }
    }

    public func watch(_ url: URL, recursive: Bool, replacing id: UUID? = nil) throws {
        let bookmark = try bookmarks.make(for: url)
        let access = try bookmarks.open(bookmark)
        let previous = try store.folders()
        if let id, !previous.contains(where: { $0.folder.id == id }) { throw LibraryError.authorization }
        if id == nil, previous.contains(where: { (try? bookmarks.open($0.bookmark).url.standardizedFileURL.path) == access.url.standardizedFileURL.path }) {
            throw LibraryError.duplicate
        }
        let folder = WatchedFolder(id: id ?? UUID(), title: access.url.lastPathComponent, recursive: recursive, available: true)
        try store.saveFolder(FolderRecord(folder: folder, bookmark: access.refreshed ?? bookmark))
        try reconcileReferences()
    }

    public func watchAccesses() throws -> [BookmarkAccess] {
        let folderBookmarks = try store.folders().map(\.bookmark)
        let fileBookmarks = try store.references().compactMap(\.bookmark)
        return (folderBookmarks + fileBookmarks).compactMap { try? bookmarks.open($0) }
    }

    public func remove(_ id: DocumentID) throws {
        try store.removeDocument(id)
        try finishFileCleanup()
    }

    public func forgetFolder(_ id: UUID) throws {
        try store.removeFolder(id)
        try finishFileCleanup()
        try store.checkpointErasure()
    }

    public func restoreExcludedFiles(in folder: UUID) throws {
        try store.restoreExclusions(in: folder)
        try reconcileReferences()
    }

    public func reindexReference(_ id: DocumentID) throws {
        guard try store.references().contains(where: { $0.id == id }) else { throw LibraryError.authorization }
        try reconcileReferences(force: id)
    }

    public func reconcileReferences(force: DocumentID? = nil) throws {
        let references = try store.references()
        let entries = Dictionary(uniqueKeysWithValues: try store.entries().map { ($0.id, $0) })
        for original in references where original.folderID == nil {
            try Task.checkCancellation()
            guard let bookmark = original.bookmark else { continue }
            do {
                let access = try bookmarks.open(bookmark)
                try withExtendedLifetime(access) {
                    try reconcile(original, url: access.url, path: access.url.path, bookmark: access.refreshed ?? bookmark,
                                  entry: entries[original.id], force: force == original.id)
                }
            } catch let error as LibraryError where error == .sourceUnavailable || error == .authorization || error == .unsupportedFormat || error == .oversized || error == .unreadable {
                let status: LibraryEntry.Status = error == .sourceUnavailable ? .missing : error == .authorization ? .unavailable : .failed
                try store.markReference(original.id, status: status)
            }
        }
        let grouped = Dictionary(grouping: references.compactMap { reference in reference.folderID.map { ($0, reference) } }, by: { $0.0 })
        for record in try store.folders() {
            try Task.checkCancellation()
            let original = grouped[record.folder.id, default: []].map(\.1)
            let access: BookmarkAccess
            let listing: FolderScan
            do {
                access = try bookmarks.open(record.bookmark)
                listing = try withExtendedLifetime(access) { try scan(access.url, recursive: record.folder.recursive) }
            } catch is CancellationError { throw CancellationError() }
            catch {
                try store.saveFolder(FolderRecord(folder: WatchedFolder(id: record.folder.id, title: record.folder.title,
                                                                       recursive: record.folder.recursive, available: false),
                                                  bookmark: record.bookmark))
                for reference in original { try store.markReference(reference.id, status: .unavailable) }
                continue
            }
            try store.saveFolder(FolderRecord(folder: WatchedFolder(id: record.folder.id, title: access.url.lastPathComponent,
                                                                   recursive: record.folder.recursive, available: true),
                                              bookmark: access.refreshed ?? record.bookmark))
            try withExtendedLifetime(access) {
                try reconcileFolder(record.folder.id, listing: listing, previous: original, entries: entries, force: force)
            }
        }
        try finishFileCleanup()
    }

    private func reconcileFolder(_ folder: UUID, listing: FolderScan, previous: [ReferenceSource],
                                 entries: [DocumentID: LibraryEntry], force: DocumentID?) throws {
        let exclusions = try store.exclusions(in: folder)
        let paths = Set(exclusions.map(\.path))
        let identities = Set(exclusions.map(\.identity))
        let byPath = Dictionary(grouping: previous, by: \.path)
        let byIdentity = Dictionary(grouping: previous, by: \.identity)
        let existingPaths = Set(listing.files.map(\.path))
        var seen: Set<DocumentID> = []
        for file in listing.files where !paths.contains(file.path) && !identities.contains(file.stamp.identity) {
            try Task.checkCancellation()
            let old = byPath[file.path]?.first(where: { !seen.contains($0.id) }) ??
                byIdentity[file.stamp.identity]?.first(where: { !seen.contains($0.id) && !existingPaths.contains($0.path) })
            let reference = old ?? ReferenceSource(id: DocumentID(), folderID: folder, bookmark: nil, path: file.path,
                                                    identity: "", stamp: "")
            seen.insert(reference.id)
            do {
                try reconcile(reference, url: file.url, path: file.path, bookmark: nil,
                              entry: entries[reference.id], force: force == reference.id)
            } catch let error as LibraryError where error == .authorization || error == .sourceUnavailable ||
                    error == .oversized || error == .unreadable {
                if old != nil { try store.markReference(reference.id, status: .unavailable) }
            }
        }
        for reference in previous where !seen.contains(reference.id) {
            try store.markReference(reference.id, status: listing.complete ? .missing : .unavailable,
                                    purgeVersion: listing.complete)
        }
    }

    private func reconcile(_ original: ReferenceSource, url: URL, path: String, bookmark: Data?,
                           entry: LibraryEntry?, force: Bool) throws {
        let stamp = try SourceStamp(url)
        var record = original
        record.path = path
        record.bookmark = bookmark
        record.identity = stamp.identity
        record.stamp = stamp.revision
        if !force, stamp.revision == original.stamp,
           let status = entry?.status, status != .missing && status != .unavailable {
            if path != original.path || bookmark != original.bookmark {
                try store.updateReference(record, title: url.lastPathComponent, restoreVersion: false)
            }
            return
        }
        if entry != nil { try store.markReference(record.id, status: .stale) }
        try stage(record, url: url, stamp: stamp, previous: entry, force: force)
    }

    private func stage(_ record: ReferenceSource, url: URL, stamp: SourceStamp,
                       previous: LibraryEntry?, force: Bool = false, collection: CollectionID? = nil) throws {
        guard let format = DocumentFormat(rawValue: url.pathExtension.lowercased()) else { throw LibraryError.unsupportedFormat }
        let version = UUID()
        let folder = referenceVersionFolder(id: record.id, version: version, under: files)
        let target = folder.appending(component: "original.\(format.rawValue)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var staged = false
        defer { if !staged { try? FileManager.default.removeItem(at: folder) } }
        let digest = try Self.copyAndDigest(from: url, to: target)
        guard try SourceStamp(url) == stamp else { throw LibraryError.sourceUnavailable }
        let document = LibraryDocument(id: record.id, version: version, title: url.lastPathComponent,
                                       format: format, digest: digest, storage: .reference)
        if !force, let previous, previous.document.digest == digest, previous.document.format == format,
           FileManager.default.isReadableFile(atPath: localURL(for: previous.document, under: files).path) {
            try store.updateReference(record, title: document.title, restoreVersion: true)
            if let collection { try store.setMembership(document: record.id, collection: collection, included: true) }
        } else {
            try store.stageReference(record, candidate: document, collection: collection)
            staged = true
        }
    }

    func referenceEligibility() throws -> @Sendable (LibraryDocument) -> Bool {
        let references = Dictionary(uniqueKeysWithValues: try store.references().map { ($0.id, $0) })
        let folders = Dictionary(uniqueKeysWithValues: try store.folders().map { ($0.folder.id, $0) })
        let bookmarks = self.bookmarks
        return { document in
            guard document.storage == .reference else { return true }
            guard let reference = references[document.id] else { return false }
            do {
                if let folderID = reference.folderID {
                    guard let folder = folders[folderID], folder.folder.available else { return false }
                    let access = try bookmarks.open(folder.bookmark)
                    return try withExtendedLifetime(access) {
                        let file = try containedFile(reference.path, in: access.url)
                        return try SourceStamp(file).revision == reference.stamp
                    }
                }
                guard let bookmark = reference.bookmark else { return false }
                let access = try bookmarks.open(bookmark)
                return try withExtendedLifetime(access) { try SourceStamp(access.url).revision == reference.stamp }
            } catch { return false }
        }
    }

    func finishFileCleanup() throws {
        var removed = false
        for item in try store.cleanupPending() where item.id != processing {
            let folder = item.version.map { referenceVersionFolder(id: item.id, version: $0, under: files) } ??
                files.appending(component: item.id.rawValue.uuidString)
            do { try FileManager.default.removeItem(at: folder) }
            catch let error as CocoaError where error.code == .fileNoSuchFile { }
            try store.finishCleanup(item)
            removed = true
        }
        if removed { try store.checkpointErasure() }
    }
}

private struct FolderScan {
    struct File {
        let url: URL
        let path: String
        let stamp: SourceStamp
    }
    let files: [File]
    let complete: Bool
}

private func scan(_ selected: URL, recursive: Bool) throws -> FolderScan {
    let root = try canonicalFileURL(selected)
    let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]
    let rootValues = try root.resourceValues(forKeys: keys)
    guard rootValues.isDirectory == true, rootValues.isPackage != true else { throw LibraryError.authorization }
    let options: FileManager.DirectoryEnumerationOptions = recursive ? [.skipsHiddenFiles, .skipsPackageDescendants] :
        [.skipsHiddenFiles, .skipsPackageDescendants, .skipsSubdirectoryDescendants]
    var complete = true
    guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys), options: options,
                                                           errorHandler: { _, _ in complete = false; return true }) else {
        throw LibraryError.authorization
    }
    let prefix = root.path == "/" ? "/" : root.path + "/"
    var files: [FolderScan.File] = []
    for case let item as URL in enumerator {
        try Task.checkCancellation()
        do {
            let values = try item.resourceValues(forKeys: keys)
            if values.isSymbolicLink == true || values.isPackage == true {
                if values.isDirectory == true { enumerator.skipDescendants() }
                continue
            }
            guard values.isRegularFile == true, DocumentFormat(rawValue: item.pathExtension.lowercased()) != nil,
                  item.path.hasPrefix(prefix) else { continue }
            let relative = String(item.path.dropFirst(prefix.count))
            let file = try containedFile(relative, in: root)
            files.append(.init(url: file, path: relative, stamp: try SourceStamp(file)))
        } catch { complete = false }
    }
    return FolderScan(files: files.sorted { $0.path < $1.path }, complete: complete)
}

func referenceVersionFolder(id: DocumentID, version: UUID, under root: URL) -> URL {
    root.appending(component: id.rawValue.uuidString, directoryHint: .isDirectory)
        .appending(component: version.uuidString, directoryHint: .isDirectory)
}
