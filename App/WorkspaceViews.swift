import DocumentProcessing
import Domain
import AnswerGeneration
import PDFKit
import Retrieval
import SwiftUI

struct LibraryWorkspace: View {
    let model: WorkspaceModel
    let add: () -> Void
    let reauthorize: (DocumentID) -> Void
    let searchSelection: (Set<DocumentID>) -> Void
    @State private var removing: LibraryEntry?
    @State private var sort = LibrarySort.name
    @State private var selection: Set<DocumentID> = []

    private enum LibrarySort: String, CaseIterable, Identifiable {
        case name = "Name", type = "Type", status = "Status", added = "Date Added"
        var id: Self { self }
    }

    private var shownEntries: [LibraryEntry] {
        let matching = model.entries.filter { entry in
            if let folder = model.libraryFolder { return entry.folderID == folder }
            if let collection = model.libraryCollection {
                return model.collections.first(where: { $0.id == collection })?.documents.contains(entry.id) == true
            }
            return true
        }
        return matching.sorted { lhs, rhs in
            switch sort {
            case .type where lhs.document.format != rhs.document.format: return lhs.document.format.rawValue < rhs.document.format.rawValue
            case .status where lhs.status != rhs.status: return lhs.status.rawValue < rhs.status.rawValue
            case .added where lhs.added != rhs.added: return (lhs.added ?? .distantPast) > (rhs.added ?? .distantPast)
            default: return lhs.document.title.localizedStandardCompare(rhs.document.title) == .orderedAscending
            }
        }
    }

    private var selectedReady: Set<DocumentID> {
        Set(shownEntries.filter { $0.status == .ready && selection.contains($0.id) }.map(\.id))
    }

    var body: some View {
        if shownEntries.isEmpty {
            ContentUnavailableView {
                Label("No documents", systemImage: "doc.on.doc")
            } description: {
                Text(model.libraryCollection != nil || model.libraryFolder != nil ? "This group has no documents yet." :
                     "Add or drop a PDF, text file, Word document, or image.")
            } actions: {
                Button("Add Files", action: add)
                    .disabled(!model.isReady || model.isImporting || model.clearingData)
            }
        } else {
            VStack(spacing: 0) {
                HStack {
                    if let name = model.collections.first(where: { $0.id == model.libraryCollection })?.name ??
                                  model.folders.first(where: { $0.id == model.libraryFolder })?.title {
                        Text(name).font(.headline)
                    }
                    Spacer()
                    if !selectedReady.isEmpty {
                        Button("Search Selected") { searchSelection(selectedReady) }
                    }
                    Picker("Sort by", selection: $sort) {
                        ForEach(LibrarySort.allCases) { Text($0.rawValue).tag($0) }
                    }.frame(maxWidth: 180)
                }.padding(12)
                List(shownEntries, selection: $selection) { entry in
                    HStack {
                        Label {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(entry.document.title).lineLimit(1)
                                Text("\(entry.document.storage == .reference ? "Read-only reference" : "Imported copy") · \(entry.status.label)")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: "doc.text")
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Menu {
                            Button("Open Source") { model.open(entry.document) }.disabled(entry.status != .ready)
                            Button("Reindex") { model.reindex(entry) }
                            if entry.document.storage == .reference && entry.folderID == nil {
                                Button("Choose Original Again…") { reauthorize(entry.id) }
                            }
                            if !model.collections.isEmpty {
                                Menu("Collections") {
                                    ForEach(model.collections) { collection in
                                        Toggle(collection.name, isOn: Binding(get: { collection.documents.contains(entry.id) },
                                                                               set: { _ in model.toggleMembership(entry, collection: collection) }))
                                    }
                                }
                            }
                            Button("Remove from Library…", role: .destructive) { removing = entry }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                        .accessibilityLabel("Actions for \(entry.document.title)")
                    }
                    .padding(.vertical, 5)
                    .tag(entry.id)
                }
                .onChange(of: selection) {
                    if selection.count == 1, let entry = shownEntries.first(where: { selectedReady.contains($0.id) }) {
                        model.open(entry.document)
                    }
                }
                .onChange(of: model.libraryCollection) { selection = [] }
                .onChange(of: model.libraryFolder) { selection = [] }
            }
            .alert("Remove from Local Mind?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                   presenting: removing) { entry in
                Button("Remove", role: .destructive) { model.remove(entry) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("Removes the local copy or preview, indexed passages, and related chats. Original files stay where they are.")
            }
        }
    }
}

extension LibraryEntry.Status {
    var label: String {
        switch self {
        case .pending: "Pending"
        case .ready: "Ready"
        case .stale: "Updating"
        case .missing: "Missing"
        case .unavailable: "Access unavailable"
        case .failed: "Indexing failed"
        }
    }
}

struct RetrievalWorkspace: View {
    @Bindable var model: WorkspaceModel
    let answering: Bool
    @FocusState private var queryFocused: Bool
    @State private var deletingChat: ChatSummary?

    var body: some View {
        VStack(spacing: 0) {
            if answering { chatControls }
            HStack {
                TextField(answering ? "Ask a question or enter a keyword" : "Search documents", text: answering ? $model.question : $model.query)
                    .accessibilityIdentifier(answering ? "ask-input" : "search-input")
                    .focused($queryFocused)
                    .onSubmit(submit)
                if model.isWorking {
                    Button("Stop", action: model.cancelRequest)
                        .keyboardShortcut(.cancelAction)
                } else {
                    Button(answering ? "Ask" : "Search", action: submit)
                        .buttonStyle(.borderedProminent)
                        .disabled(!model.isReady || input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(16)
            HStack {
                Picker("Scope", selection: $model.scopeSelection) {
                    Text("All Documents").tag(WorkspaceScope.all)
                    ForEach(model.collections) { collection in Text(collection.name).tag(WorkspaceScope.collection(collection.id)) }
                    ForEach(model.documents) { document in
                        Text(document.title).tag(WorkspaceScope.document(document.id))
                    }
                    if case .documents(let ids) = model.scopeSelection {
                        Text("Selected documents").tag(WorkspaceScope.documents(ids))
                    }
                    if case .document(let id) = model.scopeSelection, !model.documents.contains(where: { $0.id == id }) {
                        Text("Source unavailable").tag(WorkspaceScope.document(id))
                    }
                    if case .collection(let id) = model.scopeSelection, !model.collections.contains(where: { $0.id == id }) {
                        Text("Collection unavailable").tag(WorkspaceScope.collection(id))
                    }
                }
                .frame(maxWidth: 250)
                Picker("Format", selection: $model.formatFilter) {
                    Text("All Formats").tag(DocumentFormat?.none)
                    ForEach(DocumentFormat.allCases, id: \.self) { format in
                        Text(format.rawValue.uppercased()).tag(Optional(format))
                    }
                }
                Picker("Mode", selection: $model.retrievalMode) {
                    Text("Keyword").tag(RetrievalMode.keyword)
                    Text("Semantic").tag(RetrievalMode.semantic)
                    Text("Hybrid").tag(RetrievalMode.hybrid)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
            Divider()
            if model.isWorking {
                if answering && !model.hits.isEmpty {
                    ProgressView("Checking sources…").padding(12)
                    results
                } else {
                    ProgressView(answering ? "Checking sources…" : "Searching…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else if model.searched {
                if model.showingAskLookup {
                    Text("Keyword matches")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.top, 10)
                } else if let result = model.result {
                    searchStatus(result)
                }
                results
            } else if answering && !model.chatTurns.isEmpty {
                results
            } else {
                ContentUnavailableView(
                    answering ? "Ask a question" : "Search your library",
                    systemImage: answering ? "bubble.left" : "magnifyingglass",
                    description: Text(answering ? "Ask a question about your library." : "Search for words, exact phrases in quotes, or an identifier.")
                )
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .onChange(of: model.scope) { model.scopeDidChange() }
        .onChange(of: model.retrievalMode) { model.resetWorkspace() }
        .task(id: model.searchFocus) {
            await Task.yield()
            if !Task.isCancelled { queryFocused = true }
        }
        .toolbar {
            if !answering {
                Button("Focus Search", systemImage: "magnifyingglass") { queryFocused = true }
            }
        }
        .alert("Delete this chat?", isPresented: Binding(get: { deletingChat != nil }, set: { if !$0 { deletingChat = nil } }),
               presenting: deletingChat) { chat in
            Button("Delete Chat", role: .destructive) { model.deleteChat(chat) }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var chatControls: some View {
        HStack {
            Menu("Chat History", systemImage: "clock.arrow.circlepath") {
                if model.chats.isEmpty { Text("No saved chats") }
                ForEach(model.chats) { chat in
                    Menu(chat.title) {
                        Button("Open Chat") { model.selectChat(chat) }.disabled(!chat.available)
                        Button("Delete Chat…", role: .destructive) { deletingChat = chat }
                    }
                }
            }
            Button("New Chat", systemImage: "plus", action: model.newChat)
            Spacer()
        }
        .padding(.horizontal, 16).padding(.top, 12)
    }

    private var input: String { answering ? model.question : model.query }

    private func submit() {
        if answering { model.ask() } else { model.search() }
    }

    private func searchStatus(_ result: RetrievalResult) -> some View {
        HStack(spacing: 8) {
            if result.usedFallback {
                Text("Keyword search used. Semantic results are unavailable for this search.")
                if !model.semanticReady { SettingsLink() }
            } else if result.mode != .keyword {
                Text("\(result.covered) of \(result.total) passages indexed for semantic search")
            }
            Spacer(minLength: 0)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .padding(.top, result.usedFallback || result.mode != .keyword ? 10 : 0)
    }

    @ViewBuilder private var results: some View {
        if model.hits.isEmpty && model.outcome == nil && (!answering || model.chatTurns.isEmpty) {
            ContentUnavailableView.search(text: input)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if answering { transcript }
                    if let draft = model.draft {
                        VStack(alignment: .leading, spacing: 6) {
                            Label("Draft · Checking sources", systemImage: "hourglass").font(.caption).foregroundStyle(.secondary)
                            Text(draft)
                        }
                    }
                    if let outcome = model.outcome {
                        if case .answered = outcome, !model.chatTurns.isEmpty { }
                        else { answer(outcome) }
                    }
                    ForEach(model.hits) { hit in
                        Button {
                            model.open(hit.document, hit: hit)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(hit.document.title).font(.headline)
                                Text(hit.location.displayName).font(.caption).foregroundStyle(.secondary)
                                let collections = model.collections.filter { $0.documents.contains(hit.document.id) }
                                if !collections.isEmpty {
                                    Text(collections.map(\.name).joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                                }
                                Text(highlighted(hit.text)).lineLimit(3).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(.quaternary.opacity(0.35), in: .rect(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
            }
        }
    }

    private func highlighted(_ text: String) -> AttributedString {
        var snippet = AttributedString(String(text.prefix(600)))
        let term = input.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"")))
        if !term.isEmpty, let range = snippet.range(of: term, options: .caseInsensitive) {
            snippet[range].inlinePresentationIntent = .stronglyEmphasized
        }
        return snippet
    }

    private var transcript: some View {
        ForEach(model.chatTurns) { turn in
            VStack(alignment: .leading, spacing: 8) {
                Text(turn.question).font(.headline).textSelection(.enabled)
                Text(turn.answer).textSelection(.enabled)
                ForEach(turn.citations) { citation in
                    let current = model.documents.contains { $0.id == citation.source.document.id && $0.version == citation.source.document.version }
                    Button {
                        model.open(citation.source.document, hit: citation.source)
                    } label: {
                        Label(current ? "\(citation.id) · \(citation.source.location.displayName)" : "\(citation.id) · Source changed",
                              systemImage: "doc.text")
                    }
                    .disabled(!current)
                    .help(citation.quote)
                }
            }
        }
    }

    @ViewBuilder private func answer(_ outcome: AnswerOutcome) -> some View {
        switch outcome {
        case .answered(let text, let citations):
            Text(text).textSelection(.enabled)
            ForEach(citations) { citation in
                Button {
                    model.open(citation.hit.document, hit: citation.hit)
                } label: {
                    Label("\(citation.id) · \(citation.hit.location.displayName)", systemImage: "doc.text")
                }
                .help(citation.quote)
            }
        case .unavailable:
            VStack(alignment: .leading, spacing: 8) {
                Text("Search only. The on-device model is unavailable.")
                SettingsLink()
            }
        case .insufficientEvidence:
            Text("There isn’t enough evidence in your library to answer this question.")
        case .unverified:
            Text("The answer’s sources could not be verified. Review the retrieved passages below.")
        }
    }
}

struct SourcePreviewView: View {
    let source: SourcePreview

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(source.document.title).font(.headline).lineLimit(2)
            if let hit = source.hit {
                Text(hit.location.displayName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("source-location")
                if let heading = hit.location.heading {
                    Text(heading).font(.caption).foregroundStyle(.secondary)
                }
            }
            if source.document.format == .pdf {
                PDFSourceView(source: source)
                    .id(source)
                if source.hit?.location.region != nil, let excerpt = source.text {
                    Text(excerpt).font(.caption).textSelection(.enabled)
                }
            } else if source.document.format.isImage {
                ImageSourceView(source: source)
            } else {
                ScrollView {
                    Text(source.text ?? "")
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(12)
    }
}

private struct PDFSourceView: NSViewRepresentable {
    let source: SourcePreview

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.displayMode = .singlePageContinuous
        view.autoScales = true
        view.document = PDFDocument(url: source.url)
        if let location = source.hit?.location, let page = view.document?.page(at: location.index) {
            view.go(to: page)
            if location.region == nil,
               let selection = page.selection(for: NSRange(location: location.offset, length: location.length)) {
                view.setCurrentSelection(selection, animate: false)
            }
        }
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {}
}

private struct ImageSourceView: View {
    let source: SourcePreview

    var body: some View {
        if let (image, orientation) = try? RecognizedImage.thumbnail(source.url) {
            Image(decorative: image, scale: 1)
                .resizable()
                .scaledToFit()
                .accessibilityLabel(source.document.title)
                .overlay {
                    if let region = source.hit?.location.region, region.orientation == orientation {
                        GeometryReader { geometry in
                            Rectangle()
                                .strokeBorder(.yellow, lineWidth: 2)
                                .frame(width: region.width * geometry.size.width, height: region.height * geometry.size.height)
                                .offset(x: region.x * geometry.size.width, y: (1 - region.y - region.height) * geometry.size.height)
                        }
                        .accessibilityHidden(true)
                    }
                }
            if let excerpt = source.text { Text(excerpt).textSelection(.enabled) }
        } else {
            Text("This image could not be opened.")
        }
    }
}

struct IndexingWorkspace: View {
    let model: WorkspaceModel

    var body: some View {
        VStack(spacing: 8) {
            if model.indexingSemantic {
                ProgressView("Building the semantic index…").padding(12)
            }
            if model.isImporting {
                HStack {
                    ProgressView("Copying files…")
                    Button("Stop Copying", action: model.cancelImport)
                }
                .padding(12)
            }
            if model.jobs.isEmpty {
                ContentUnavailableView("No indexing activity", systemImage: "clock.arrow.circlepath")
            } else {
                List(model.jobs) { job in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(job.document.title).font(.headline).lineLimit(1)
                            Spacer()
                            if job.canCancel { Button("Cancel") { model.cancel(job) } }
                            if job.canRetry { Button("Retry") { model.retry(job) } }
                        }
                        if job.state == .extracting && job.totalUnits > 0 {
                            ProgressView(value: Double(job.completedUnits), total: Double(job.totalUnits)) {
                                Text("Extracting text")
                            }
                        } else {
                            Text(jobLabel(job)).foregroundStyle(.secondary)
                        }
                        if job.warnings > 0 {
                            Text("\(job.warnings) pages had no readable text.").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    private func jobLabel(_ job: IndexingJob) -> String {
        switch job.state {
        case .pending: "Queued"
        case .extracting: "Extracting text…"
        case .committing: "Publishing index…"
        case .retryWaiting: "Retry scheduled after a storage error"
        case .completed: "Ready"
        case .failed: job.error?.errorDescription ?? "Indexing failed."
        case .cancelled: "Cancelled"
        }
    }
}

extension SourceLocation {
    var displayName: String {
        switch kind {
        case .page: "Page \(index + 1)"
        case .paragraph: "Paragraph \(index + 1)"
        case .image: "Image text"
        }
    }
}
