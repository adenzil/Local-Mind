import DocumentProcessing
import Domain
import Foundation
import AnswerGeneration
import LocalMindMLX
import Observation
import Retrieval

@MainActor @Observable
final class WorkspaceModel {
    private let answerer: DocumentAnswerer
    private var library: ManagedLibrary?
    private var searchEngine: SemanticSearch?
    private var modelFolder: URL?
    private var starting = false
    @ObservationIgnored private var embedder: E5Embedder?
    @ObservationIgnored private var request: Task<Void, Never>?
    @ObservationIgnored private var importTask: Task<Void, Never>?
    @ObservationIgnored private var sourceTask: Task<Void, Never>?
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var modelTask: Task<Void, Never>?
    @ObservationIgnored private var semanticWorker: Task<Void, Never>?
    @ObservationIgnored private var semanticNeedsRefresh = false
    @ObservationIgnored private let events = FolderEvents()
    @ObservationIgnored private var reconcileTask: Task<Void, Never>?
    @ObservationIgnored private var reconcilePoll: Task<Void, Never>?
    @ObservationIgnored private var requestToken: UUID?
    @ObservationIgnored private var historyLoad: Task<Void, Never>?

    var documents: [LibraryDocument] = []
    var entries: [LibraryEntry] = []
    var folders: [WatchedFolder] = []
    var collections: [LibraryCollection] = []
    var chats: [ChatSummary] = []
    var activeChat: ChatSummary?
    var chatTurns: [ChatTurn] = []
    var libraryCollection: CollectionID?
    var libraryFolder: UUID?
    var jobs: [IndexingJob] = []
    var question = ""
    var query = ""
    var hits: [SearchHit] = []
    var outcome: AnswerOutcome?
    var preview: SourcePreview?
    var notice: String?
    var existingCopy: LibraryDocument?
    var isReady = false
    var isImporting = false
    var isWorking = false
    var searched = false
    var showingAskLookup = false
    var scopeSelection = WorkspaceScope.all
    var formatFilter: DocumentFormat?
    var draft: String?
    var storageBytes: Int64?
    var clearingData = false
    var searchFocus = 0
    var requestingFolder = false
    var inspectorToggle = 0
    var retrievalMode: RetrievalMode = .hybrid
    var result: RetrievalResult?
    var semanticReady = false
    var semanticFilesPresent = false
    var changingSemanticModel = false
    var indexingSemantic = false
    var semanticNotice: String?

    init(answerer: DocumentAnswerer) { self.answerer = answerer }

    func start() async {
        guard library == nil, !starting else { return }
        starting = true
        defer { starting = false }
        do {
            let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            let root = support.appending(path: "LocalMind", directoryHint: .isDirectory)
            let library = try ManagedLibrary(root: root)
            self.library = library
            searchEngine = SemanticSearch(corpus: library)
            let folder = root.appending(path: "Models/e5/\(E5Assets.revision)", directoryHint: .isDirectory)
            modelFolder = folder
            do { try await library.reconcileReferences() } catch { report(error) }
            try await refreshLibrary(library)
            try await refreshWatch(library)
            isReady = true
            startWorker()
            semanticFilesPresent = FileManager.default.fileExists(atPath: folder.path)
            if semanticFilesPresent { loadSemanticModel(from: nil) }
            try await library.cleanUpInterruptedCopies()
        } catch {
            report(error)
        }
    }

    func importFiles(_ urls: [URL], as storage: DocumentStorage = .imported, replacing id: DocumentID? = nil,
                     collection: CollectionID? = nil) {
        guard let library, importTask == nil, !clearingData, !urls.isEmpty else { return }
        isImporting = true
        notice = nil
        existingCopy = nil
        importTask = Task {
            defer {
                importTask = nil
                isImporting = false
            }
            var completed = 0
            var failures: [String] = []
            for url in urls {
                do {
                    try Task.checkCancellation()
                    if storage == .reference {
                        _ = try await library.reference(url, replacing: id, collection: collection)
                    } else {
                        _ = try await library.enqueue(url, collection: collection)
                    }
                    completed += 1
                    startWorker()
                } catch is CancellationError {
                    break
                } catch LibraryError.duplicate where storage == .imported {
                    if existingCopy == nil { existingCopy = try? await library.existingCopy(of: url) }
                    failures.append(Self.message(LibraryError.duplicate))
                } catch {
                    failures.append(Self.message(error))
                }
            }
            do {
                try await refreshLibrary(library)
                try await refreshWatch(library)
                if Task.isCancelled {
                    notice = "Import cancelled."
                } else if !failures.isEmpty {
                    let summary = failures.count == 1 ? failures[0] : "\(failures.count) files could not be imported. \(failures[0])"
                    notice = completed == 0 ? summary : "\(completed) queued. \(summary)"
                }
            } catch {
                report(error)
            }
        }
    }

    func cancelImport() { importTask?.cancel() }

    func folderPreview(_ url: URL, recursive: Bool) async throws -> Int {
        guard let library else { throw LibraryError.storage }
        return try await library.previewFolder(url, recursive: recursive)
    }

    func watch(_ url: URL, recursive: Bool, replacing id: UUID?) {
        changeLibrary { try await $0.watch(url, recursive: recursive, replacing: id) }
    }

    func remove(_ document: LibraryEntry) {
        resetWorkspace()
        changeLibrary { try await $0.remove(document.id) }
    }

    func remove(_ folder: WatchedFolder) {
        resetWorkspace()
        changeLibrary { try await $0.forgetFolder(folder.id) }
    }

    func restoreExcluded(_ folder: WatchedFolder) {
        changeLibrary { try await $0.restoreExcludedFiles(in: folder.id) }
    }

    func reindex(_ entry: LibraryEntry) {
        changeLibrary { try await $0.reindex(entry) }
    }

    func saveCollection(_ name: String, editing id: CollectionID?) {
        changeLibrary { _ = try await $0.saveCollection(id: id, name: name) }
    }

    func removeCollection(_ collection: LibraryCollection) {
        if libraryCollection == collection.id { libraryCollection = nil }
        changeLibrary { try await $0.removeCollection(collection.id) }
    }

    func toggleMembership(_ document: LibraryEntry, collection: LibraryCollection) {
        let included = !collection.documents.contains(document.id)
        resetWorkspace()
        changeLibrary { try await $0.setMembership(document: document.id, collection: collection.id, included: included) }
    }

    func newChat() {
        resetWorkspace()
        historyLoad?.cancel()
        activeChat = nil
        chatTurns = []
        question = ""
    }

    func selectChat(_ chat: ChatSummary) {
        guard let library, chat.available else { return }
        newChat()
        scopeSelection = WorkspaceScope(chat.scope)
        if case .formats(_, let formats) = chat.scope { formatFilter = formats.first }
        else { formatFilter = nil }
        activeChat = chat
        historyLoad = Task {
            do {
                let turns = try await library.turns(in: chat.id)
                try Task.checkCancellation()
                guard activeChat?.id == chat.id else { return }
                chatTurns = turns
            } catch is CancellationError { return }
            catch { newChat(); report(error) }
        }
    }

    func deleteChat(_ chat: ChatSummary) {
        if activeChat?.id == chat.id { newChat() }
        changeLibrary { try await $0.deleteChat(chat.id) }
    }

    func clearHistory() {
        newChat()
        changeLibrary { try await $0.clearHistory() }
    }

    func clearLibrary() {
        guard let library, !clearingData else { return }
        newChat()
        importTask?.cancel()
        reconcileTask?.cancel()
        semanticWorker?.cancel()
        semanticNeedsRefresh = false
        libraryFolder = nil
        libraryCollection = nil
        scopeSelection = .all
        clearingData = true
        Task {
            defer { clearingData = false }
            do { try await library.clearLibrary() } catch { report(error) }
            do {
                await searchEngine?.unload()
                try await refreshLibrary(library)
                try await refreshWatch(library)
                startWorker()
                storageBytes = try await library.storageUsage()
            } catch { report(error) }
        }
    }

    func updateStorageUsage() async {
        guard let library else { return }
        do { storageBytes = try await library.storageUsage() }
        catch { if !Task.isCancelled { storageBytes = nil } }
    }

    var scope: SearchScope {
        let base = scopeSelection.scope
        return formatFilter.map { SearchScope.formats(base, [$0]) } ?? base
    }

    func scopeDidChange() {
        resetWorkspace()
        if let activeChat, activeChat.scope != scope { newChat() }
    }

    private func changeLibrary(_ operation: @escaping @Sendable (ManagedLibrary) async throws -> Void) {
        guard let library, !clearingData else { return }
        Task {
            do { try await operation(library) }
            catch { report(error) }
            do {
                try await refreshLibrary(library)
                try await refreshWatch(library)
                startWorker()
            } catch { report(error) }
        }
    }

    private func refreshLibrary(_ library: ManagedLibrary) async throws {
        let updated = try await library.entries()
        if entries != updated {
            entries = updated
            documents = updated.filter { $0.status == .ready }.map(\.document)
            let current = Set(documents)
            if preview.map({ !current.contains($0.document) }) == true || hits.contains(where: { !current.contains($0.document) }) {
                resetWorkspace()
            }
            await searchEngine?.unload()
        }
        jobs = try await library.jobs()
        folders = try await library.watchedFolders()
        let updatedCollections = try await library.collections()
        if collections != updatedCollections {
            collections = updatedCollections
            if case .collection = scopeSelection { resetWorkspace() }
        }
        chats = try await library.chats()
        if let activeChat, !chats.contains(where: { $0.id == activeChat.id && $0.available }) { newChat() }
    }

    private func refreshWatch(_ library: ManagedLibrary) async throws {
        events.replace(try await library.watchAccesses()) { [weak self] in
            Task { @MainActor in self?.scheduleReconcile() }
        }
        let tracking = !folders.isEmpty || entries.contains { $0.document.storage == .reference }
        if tracking && reconcilePoll == nil {
            reconcilePoll = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(10)) } catch { return }
                    self?.scheduleReconcile()
                }
            }
        } else if !tracking {
            reconcilePoll?.cancel()
            reconcilePoll = nil
        }
    }

    private func scheduleReconcile() {
        guard let library else { return }
        reconcileTask?.cancel()
        reconcileTask = Task {
            do {
                try await Task.sleep(for: .milliseconds(400))
                try await library.reconcileReferences()
                try await refreshLibrary(library)
                try await refreshWatch(library)
                startWorker()
            } catch is CancellationError {
                return
            } catch { report(error) }
        }
    }

    func installSemanticModel(from source: URL) { loadSemanticModel(from: source) }

    func cancelModelSetup() { modelTask?.cancel() }

    func removeSemanticModel() {
        guard let modelFolder, modelTask == nil else { return }
        changingSemanticModel = true
        modelTask = Task {
            defer {
                changingSemanticModel = false
                modelTask = nil
            }
            resetWorkspace()
            semanticNeedsRefresh = false
            semanticWorker?.cancel()
            await semanticWorker?.value
            if Task.isCancelled {
                scheduleSemanticIndexing()
                return
            }
            embedder = nil
            semanticReady = false
            await searchEngine?.unload()
            do {
                if FileManager.default.fileExists(atPath: modelFolder.path) {
                    try FileManager.default.removeItem(at: modelFolder)
                }
                semanticFilesPresent = false
                semanticNotice = nil
            } catch {
                semanticNotice = "Local Mind could not remove the model folder. Try again."
            }
        }
    }

    private func loadSemanticModel(from source: URL?) {
        guard let modelFolder, modelTask == nil else { return }
        changingSemanticModel = true
        semanticNotice = nil
        modelTask = Task {
            defer {
                changingSemanticModel = false
                modelTask = nil
            }
            do {
                if let source {
                    try await E5Assets.install(from: source, at: modelFolder)
                    semanticFilesPresent = true
                }
                let ready = try await E5Embedder.load(from: modelFolder)
                try Task.checkCancellation()
                embedder = ready
                semanticReady = true
                scheduleSemanticIndexing()
            } catch is CancellationError {
                return
            } catch {
                semanticNotice = "The E5 files could not be verified or loaded. Choose the pinned model folder and try again."
            }
        }
    }

    private func scheduleSemanticIndexing() {
        guard let embedder, let searchEngine else { return }
        semanticNeedsRefresh = true
        guard semanticWorker == nil else { return }
        indexingSemantic = true
        semanticWorker = Task {
            defer {
                indexingSemantic = false
                semanticWorker = nil
            }
            do {
                while semanticNeedsRefresh {
                    semanticNeedsRefresh = false
                    try await searchEngine.backfill(using: embedder)
                }
            } catch is CancellationError {
                return
            } catch {
                semanticNotice = "Some passages could not be indexed for semantic search. Keyword search is available."
            }
        }
    }

    func cancel(_ job: IndexingJob) {
        guard let library else { return }
        Task {
            do {
                try await library.cancelJob(job)
                jobs = try await library.jobs()
            } catch { report(error) }
        }
    }

    func retry(_ job: IndexingJob) {
        guard let library else { return }
        Task {
            do {
                try await library.retryJob(job)
                jobs = try await library.jobs()
                startWorker()
            } catch { report(error) }
        }
    }

    private func startWorker() {
        guard let library, worker == nil else { return }
        worker = Task {
            let progress = Task {
                while !Task.isCancelled {
                    do {
                        jobs = try await library.jobs()
                        try await Task.sleep(for: .milliseconds(400))
                    } catch { return }
                }
            }
            defer {
                progress.cancel()
                worker = nil
            }
            do {
                while !Task.isCancelled {
                    if try await library.runNextJob() {
                        try await refreshLibrary(library)
                        scheduleSemanticIndexing()
                    } else if let deadline = try await library.nextJobWake() {
                        try await Task.sleep(for: .seconds(max(0.1, min(deadline.timeIntervalSinceNow, 1))))
                    } else {
                        break
                    }
                }
                jobs = try await library.jobs()
            } catch is CancellationError {
                return
            } catch { report(error) }
        }
    }

    func search() { retrieve(query, answering: false) }
    func ask() { retrieve(question, answering: true) }

    func cancelRequest() {
        request?.cancel()
        request = nil
        requestToken = nil
        draft = nil
        isWorking = false
    }

    func resetWorkspace() {
        cancelRequest()
        sourceTask?.cancel()
        preview = nil
        hits = []
        outcome = nil
        result = nil
        searched = false
        showingAskLookup = false
    }

    func open(_ document: LibraryDocument, hit: SearchHit? = nil) {
        guard let library else { return }
        sourceTask?.cancel()
        preview = nil
        sourceTask = Task {
            do {
                let url = try await library.sourceURL(for: document)
                var text = hit?.text
                if text == nil && document.format != .pdf && !document.format.isImage {
                    text = try await library.previewText(for: document)
                }
                try Task.checkCancellation()
                preview = SourcePreview(document: document, url: url, hit: hit, text: text)
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled { report(error) }
            }
        }
    }

    func report(_ error: any Error) { notice = Self.message(error) }

    private func retrieve(_ text: String, answering: Bool) {
        guard let library, let searchEngine, !clearingData, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let scope = self.scope
        let lookup = answering && AskIntent(text) == .keywordLookup
        let mode: RetrievalMode = lookup ? .keyword : retrievalMode
        let provider = embedder
        let generating = answering && !lookup
        let chat = generating ? activeChat?.id : nil
        let context = generating ? chatTurns.suffix(2).map(\.question) : []
        resetWorkspace()
        notice = nil
        isWorking = true
        let token = UUID()
        requestToken = token
        request = Task {
            defer {
                if requestToken == token { isWorking = false; draft = nil }
            }
            do {
                let revision = generating ? try await library.historyRevision() : nil
                let retrievalText = context.last.map { text + "\n" + String($0.prefix(160)) } ?? text
                let retrieval = try await searchEngine.search(retrievalText, scope: scope, mode: mode, using: provider)
                try Task.checkCancellation()
                let evidence = retrieval.hits
                result = retrieval
                hits = evidence
                searched = true
                showingAskLookup = lookup
                if let revision {
                    let supplied = Array(evidence.prefix(4))
                    try await library.validate(supplied)
                    let answer = try await answerer.answer(question: text, hits: evidence, priorQuestions: context) { [weak self] text in
                        await self?.showDraft(text, token: token)
                    }
                    try Task.checkCancellation()
                    try await library.validate(supplied)
                    try Task.checkCancellation()
                    if case .answered(let answerText, let citations) = answer {
                        let turn = ChatTurn(question: text, answer: answerText, citations: citations.map {
                            CitationSnapshot(id: $0.id, quote: $0.quote, source: $0.hit)
                        })
                        let id = try await library.saveTurn(turn, chat: chat, scope: scope, revision: revision, evidence: supplied)
                        try Task.checkCancellation()
                        let summaries = try await library.chats()
                        try Task.checkCancellation()
                        guard let saved = summaries.first(where: { $0.id == id && $0.available }) else {
                            throw LibraryError.sourceUnavailable
                        }
                        chats = summaries
                        activeChat = saved
                        let turns = try await library.turns(in: id)
                        try Task.checkCancellation()
                        chatTurns = turns
                    }
                    outcome = answer
                }
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled {
                    hits = []
                    result = nil
                    report(error)
                }
            }
        }
    }

    private func showDraft(_ text: String?, token: UUID) {
        if requestToken == token && !Task.isCancelled { draft = text }
    }

    private static func message(_ error: any Error) -> String {
        (error as? LibraryError)?.errorDescription ?? "Local Mind could not complete the operation. Try again."
    }
}

enum WorkspaceScope: Hashable {
    case all, collection(CollectionID), document(DocumentID), documents(Set<DocumentID>)

    init(_ scope: SearchScope) {
        switch scope {
        case .all: self = .all
        case .collection(let id): self = .collection(id)
        case .documents(let ids):
            if ids.count == 1, let id = ids.first { self = .document(id) }
            else { self = .documents(ids) }
        case .formats(let base, _): self.init(base)
        }
    }

    var scope: SearchScope {
        switch self {
        case .all: .all
        case .collection(let id): .collection(id)
        case .document(let id): .documents([id])
        case .documents(let ids): .documents(ids)
        }
    }
}

struct SourcePreview: Hashable {
    let document: LibraryDocument
    let url: URL
    let hit: SearchHit?
    let text: String?
}
