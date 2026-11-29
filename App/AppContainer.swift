import FoundationModels
import AnswerGeneration

struct AppContainer {
    let systemModel: SystemLanguageModel = .default

    @MainActor func makeWorkspace() -> WorkspaceModel {
        WorkspaceModel(answerer: DocumentAnswerer(model: systemModel))
    }
}

import CoreServices
import DocumentProcessing
import Foundation

@MainActor final class FolderEvents {
    private var stream: FSEventStreamRef?
    private var accesses: [BookmarkAccess] = []

    func replace(_ newAccesses: [BookmarkAccess], onChange: @escaping @Sendable () -> Void) {
        let paths = Set(newAccesses.map { $0.url.path })
        if stream != nil && Set(accesses.map { $0.url.path }) == paths { return }
        stop()
        guard !paths.isEmpty else { return }

        let box = FolderEventCallback(onChange)
        let pointer = Unmanaged.passUnretained(box).toOpaque()
        var context = FSEventStreamContext(version: 0, info: pointer, retain: { info in
            guard let info else { return nil }
            return UnsafeRawPointer(Unmanaged<FolderEventCallback>.fromOpaque(info).retain().toOpaque())
        }, release: { info in
            if let info { Unmanaged<FolderEventCallback>.fromOpaque(info).release() }
        }, copyDescription: nil)
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot)
        let created = withExtendedLifetime(box) {
            FSEventStreamCreate(nil, { _, info, _, _, _, _ in
                guard let info else { return }
                Unmanaged<FolderEventCallback>.fromOpaque(info).takeUnretainedValue().signal()
            }, &context, paths.sorted() as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.25, flags)
        }
        guard let created else { return }
        FSEventStreamSetDispatchQueue(created, .main)
        if FSEventStreamStart(created) {
            stream = created
            accesses = newAccesses
        } else {
            FSEventStreamInvalidate(created)
            FSEventStreamRelease(created)
        }
    }

    private func stop() {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.stream = nil
        }
        accesses = []
    }

    isolated deinit { stop() }
}

private final class FolderEventCallback: Sendable {
    let signal: @Sendable () -> Void
    init(_ signal: @escaping @Sendable () -> Void) { self.signal = signal }
}
