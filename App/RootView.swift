import Domain
import SwiftUI
import UniformTypeIdentifiers

enum WorkspaceSection: String, CaseIterable {
    case library
    case search
    case ask
    case indexing

    var title: LocalizedStringKey {
        switch self {
        case .library: "All Documents"
        case .search: "Search"
        case .ask: "Ask"
        case .indexing: "Indexing"
        }
    }

    var icon: String {
        switch self {
        case .library: "doc.on.doc"
        case .search: "magnifyingglass"
        case .ask: "bubble.left"
        case .indexing: "clock.arrow.circlepath"
        }
    }

}

struct RootView: View {
    @Binding var section: WorkspaceSection
    let model: WorkspaceModel
    @State private var showsInspector = true
    @State private var showsInspectorSheet = false
    @State private var showsImporter = false
    @State private var importMode: ImportMode = .copy
    @State private var folderReview: FolderSelection?
    @State private var removingFolder: WatchedFolder?
    @State private var importReview: FileSelection?
    @State private var editingCollection: LibraryCollection?
    @State private var showingCollectionEditor = false
    @State private var collectionName = ""
    @State private var removingCollection: LibraryCollection?
    @State private var onboarding = false
    @AppStorage("completedLocalMindOnboarding") private var completedOnboarding = false

    var body: some View {
        GeometryReader { geometry in
            workspace(isCompact: geometry.size.width < 1040)
        }
        .task {
            await model.start()
            if model.isReady && !completedOnboarding {
                onboarding = model.entries.isEmpty
                if !onboarding { completedOnboarding = true }
            }
        }
        .onChange(of: section) { model.resetWorkspace() }
        .onChange(of: model.requestingFolder) {
            if model.requestingFolder {
                model.requestingFolder = false
                choose(.folder(nil))
            }
        }
        .fileImporter(isPresented: $showsImporter, allowedContentTypes: importMode.isFolder ? [.folder] : supportedTypes,
                      allowsMultipleSelection: importMode.multiple) { result in
            switch result {
            case .success(let urls):
                switch importMode {
                case .copy: importReview = FileSelection(urls: urls, storage: .imported)
                case .reference(let id):
                    if let id { model.importFiles(urls, as: .reference, replacing: id) }
                    else { importReview = FileSelection(urls: urls, storage: .reference) }
                case .folder(let old):
                    if let url = urls.first { folderReview = FolderSelection(url: url, old: old) }
                }
            case .failure(let error): model.report(error)
            }
        }
        .sheet(item: $folderReview) { selection in
            WatchFolderReview(model: model, selection: selection)
        }
        .sheet(item: $importReview) { selection in
            ImportReview(model: model, selection: selection)
        }
        .sheet(isPresented: $onboarding) {
            VStack(alignment: .leading, spacing: 16) {
                Label("Your documents stay on this Mac", systemImage: "lock.shield").font(.title2)
                Text("Search is available as soon as you add documents. Apple Intelligence handles answers on-device when enabled. The E5 model is optional for semantic search.")
                HStack {
                    SettingsLink()
                    Spacer()
                    Button("Continue to Library") {
                        completedOnboarding = true
                        section = .library
                        onboarding = false
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(24).frame(width: 440)
            .interactiveDismissDisabled()
        }
        .alert(editingCollection == nil ? "New Collection" : "Rename Collection", isPresented: $showingCollectionEditor) {
            TextField("Collection name", text: $collectionName)
            Button("Save") { model.saveCollection(collectionName, editing: editingCollection?.id) }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Delete this collection?", isPresented: Binding(get: { removingCollection != nil }, set: { if !$0 { removingCollection = nil } }),
               presenting: removingCollection) { collection in
            Button("Delete Collection", role: .destructive) { model.removeCollection(collection) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Documents stay in the library and in their other collections.")
        }
        .alert("Stop watching this folder?", isPresented: Binding(get: { removingFolder != nil }, set: { if !$0 { removingFolder = nil } }),
               presenting: removingFolder) { folder in
            Button("Stop Watching", role: .destructive) { model.remove(folder) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Removes its references, search index, and related chats from Local Mind. Original files stay in the folder.")
        }
    }

    private var supportedTypes: [UTType] {
        [.pdf, .plainText, .png, .jpeg, .heic, .heif] + ["md", "markdown", "docx"].compactMap { UTType(filenameExtension: $0) }
    }

    private func choose(_ mode: ImportMode) {
        importMode = mode
        showsImporter = true
    }

    private func workspace(isCompact: Bool) -> some View {
        NavigationSplitView {
            List(selection: $section) {
                Section("Library") {
                    ForEach(WorkspaceSection.allCases, id: \.self) { item in
                        Label(item.title, systemImage: item.icon)
                            .tag(item)
                            .simultaneousGesture(TapGesture().onEnded {
                                if item == .library { model.libraryCollection = nil; model.libraryFolder = nil }
                            })
                    }
                }
                Section("Collections") {
                    ForEach(model.collections) { collection in
                        Button {
                            model.libraryCollection = collection.id
                            model.libraryFolder = nil
                            section = .library
                        } label: {
                            Label(collection.name, systemImage: model.libraryCollection == collection.id ? "folder.fill" : "folder")
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("Rename…") { editCollection(collection) }
                            Button("Delete Collection…", role: .destructive) { removingCollection = collection }
                        }
                    }
                    Button { editCollection(nil) } label: { Label("New Collection…", systemImage: "plus") }
                        .buttonStyle(.plain)
                        .disabled(!model.isReady)
                }
                if !model.folders.isEmpty {
                    Section("Watched Folders") {
                        ForEach(model.folders) { folder in
                            Menu {
                                Button("Show Documents") {
                                    model.libraryCollection = nil
                                    model.libraryFolder = folder.id
                                    section = .library
                                }
                                Button("Choose Folder Again…") { choose(.folder(folder)) }
                                Button("Restore Excluded Files") { model.restoreExcluded(folder) }
                                Button("Stop Watching…", role: .destructive) { removingFolder = folder }
                            } label: {
                                Label(folder.title, systemImage: folder.available ? "folder" : "folder.badge.questionmark")
                            }
                            .accessibilityLabel(folder.available ? folder.title : "\(folder.title), unavailable")
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 190, ideal: 224, max: 250)
        } detail: {
            VStack(spacing: 0) {
                if let notice = model.notice {
                    HStack {
                        Text(notice)
                        Spacer()
                        if let existing = model.existingCopy {
                            Button("Open Existing Copy") { model.open(existing); model.existingCopy = nil; model.notice = nil }
                        }
                        Button("Dismiss", systemImage: "xmark") { model.notice = nil; model.existingCopy = nil }
                            .labelStyle(.iconOnly)
                    }
                    .padding(12)
                }
                detail
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .navigationTitle(section.title)
        }
        .inspector(isPresented: isCompact ? .constant(false) : $showsInspector) {
            sourcePanel.inspectorColumnWidth(min: 240, ideal: 320, max: 420)
        }
        .sheet(isPresented: $showsInspectorSheet) {
            VStack {
                sourcePanel
                Button("Done") { showsInspectorSheet = false }
                    .keyboardShortcut(.cancelAction)
                    .padding(.bottom, 20)
            }
            .frame(width: model.preview == nil ? 360 : 560, height: model.preview == nil ? 240 : 480)
        }
        .onChange(of: isCompact) {
            if !isCompact { showsInspectorSheet = false }
        }
        .onChange(of: model.preview) {
            guard model.preview != nil else { return }
            if isCompact { showsInspectorSheet = true } else { showsInspector = true }
        }
        .onChange(of: model.inspectorToggle) { toggleInspector(isCompact: isCompact) }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Add Files", systemImage: "plus") { choose(.copy) }
                    .keyboardShortcut("o")
                    .disabled(!model.isReady || model.isImporting || model.clearingData)
                    .accessibilityIdentifier("add-files")
            }
            ToolbarItem(placement: .primaryAction) {
                Menu("Sources", systemImage: "folder") {
                    Button("Reference Files…") { choose(.reference(nil)) }
                    Button("Watch Folder…") { choose(.folder(nil)) }
                }
                .accessibilityLabel("Sources")
                .help("Reference files or watch a folder")
                .disabled(!model.isReady || model.isImporting || model.clearingData)
            }
            ToolbarItem(placement: .primaryAction) {
                Button { toggleInspector(isCompact: isCompact) } label: {
                    Label(
                        !isCompact && showsInspector ? "Hide Source Inspector" : "Show Source Inspector",
                        systemImage: "sidebar.right"
                    )
                }
                .accessibilityIdentifier("source-inspector")
            }
        }
    }

    private func toggleInspector(isCompact: Bool) {
        if isCompact { showsInspectorSheet.toggle() }
        else { showsInspector.toggle() }
    }

    @ViewBuilder private var detail: some View {
        switch section {
        case .library:
            LibraryWorkspace(model: model, add: { choose(.copy) }, reauthorize: { choose(.reference($0)) }) { ids in
                if ids.count == 1, let id = ids.first { model.scopeSelection = .document(id) }
                else { model.scopeSelection = .documents(ids) }
                model.resetWorkspace()
                section = .search
            }
                .dropDestination(for: URL.self) { urls, _ in
                    guard model.isReady && !model.isImporting && urls.contains(where: \.isFileURL) else { return false }
                    importReview = FileSelection(urls: urls.filter(\.isFileURL), storage: .imported)
                    return true
                }
        case .search:
            RetrievalWorkspace(model: model, answering: false)
        case .ask:
            RetrievalWorkspace(model: model, answering: true)
        case .indexing:
            IndexingWorkspace(model: model)
        }
    }

    private func editCollection(_ collection: LibraryCollection?) {
        editingCollection = collection
        collectionName = collection?.name ?? ""
        showingCollectionEditor = true
    }

    @ViewBuilder private var sourcePanel: some View {
        if let preview = model.preview {
            SourcePreviewView(source: preview)
        } else {
            ContentUnavailableView(
                "No source selected",
                systemImage: "doc.text.magnifyingglass",
                description: Text("Select a document or passage to preview it here.")
            )
            .accessibilityIdentifier("empty-source-inspector")
        }
    }
}

private enum ImportMode {
    case copy, reference(DocumentID?), folder(WatchedFolder?)

    var isFolder: Bool { if case .folder = self { true } else { false } }
    var multiple: Bool {
        switch self {
        case .copy, .reference(nil): true
        default: false
        }
    }
}

private struct FolderSelection: Identifiable {
    let url: URL
    let old: WatchedFolder?
    var id: URL { url }
}

private struct FileSelection: Identifiable {
    let id = UUID()
    let urls: [URL]
    let storage: DocumentStorage
}

private struct ImportReview: View {
    let model: WorkspaceModel
    let selection: FileSelection
    @Environment(\.dismiss) private var dismiss
    @State private var storage: DocumentStorage
    @State private var collection: CollectionID?

    init(model: WorkspaceModel, selection: FileSelection) {
        self.model = model
        self.selection = selection
        _storage = State(initialValue: selection.storage)
        _collection = State(initialValue: model.libraryCollection)
    }

    private var supported: [URL] {
        selection.urls.filter { DocumentFormat(rawValue: $0.pathExtension.lowercased()) != nil }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add \(supported.count) files").font(.headline)
            if supported.count < selection.urls.count {
                Text("\(selection.urls.count - supported.count) unsupported items will be skipped.").foregroundStyle(.secondary)
            }
            List(supported, id: \.self) { url in Text(url.lastPathComponent).lineLimit(1) }
                .frame(height: 100)
            Picker("Storage", selection: $storage) {
                Text("Import a copy").tag(DocumentStorage.imported)
                Text("Reference originals (read-only)").tag(DocumentStorage.reference)
            }
            .pickerStyle(.radioGroup)
            Picker("Collection", selection: $collection) {
                Text("None").tag(CollectionID?.none)
                ForEach(model.collections) { item in Text(item.name).tag(Optional(item.id)) }
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(storage == .imported ? "Import" : "Add References") {
                    model.importFiles(supported, as: storage, collection: collection)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(supported.isEmpty)
            }
        }
        .padding(24).frame(width: 420)
    }
}

private struct WatchFolderReview: View {
    let model: WorkspaceModel
    let selection: FolderSelection
    @Environment(\.dismiss) private var dismiss
    @State private var recursive: Bool
    @State private var count: Int?
    @State private var failed = false

    init(model: WorkspaceModel, selection: FolderSelection) {
        self.model = model
        self.selection = selection
        _recursive = State(initialValue: selection.old?.recursive ?? false)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(selection.url.lastPathComponent, systemImage: "folder").font(.headline)
            Text("Local Mind reads supported files while the app is open. It keeps an index and a local preview for the current version.")
            Toggle("Include subfolders", isOn: $recursive)
            if let count { Text("\(count) supported files") }
            else if failed { Text("Could not read this folder. Choose it again to restore access.") }
            else { ProgressView("Checking folder…") }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Watch Folder") {
                    model.watch(selection.url, recursive: recursive, replacing: selection.old?.id)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(count == nil)
            }
        }
        .frame(width: 380)
        .padding(24)
        .task(id: recursive) {
            count = nil
            failed = false
            do {
                let preview = try await model.folderPreview(selection.url, recursive: recursive)
                try Task.checkCancellation()
                count = preview
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }
}
