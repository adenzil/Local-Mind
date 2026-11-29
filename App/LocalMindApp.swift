import SwiftUI

@main
struct LocalMindApp: App {
    @AppStorage("workspaceSection") private var section: WorkspaceSection = .library
    private let container: AppContainer
    @State private var model: WorkspaceModel

    init() {
        let container = AppContainer()
        self.container = container
        _model = State(initialValue: container.makeWorkspace())
    }

    var body: some Scene {
        Window("Local Mind", id: "workspace") {
            RootView(section: $section, model: model)
                .frame(minWidth: 780, minHeight: 560)
        }
        .defaultSize(width: 1200, height: 800)
        .commands {
            CommandMenu("Sources") {
                Button("Watch Folder…") { model.requestingFolder = true }
                    .keyboardShortcut("o", modifiers: [.command, .shift])
                    .disabled(!model.isReady || model.isImporting || model.clearingData)
            }
            CommandMenu("Navigate") {
                Button("All Documents") { section = .library }
                    .keyboardShortcut("1")
                Button("Search") { section = .search }
                    .keyboardShortcut("2")
                Button("Ask") { section = .ask }
                    .keyboardShortcut("3")
                Button("Indexing") { section = .indexing }
                    .keyboardShortcut("4")
                Button("Find in Library") {
                    section = .search
                    model.searchFocus += 1
                }
                .keyboardShortcut("f")
                Button("New Chat") {
                    section = .ask
                    model.newChat()
                }
                .keyboardShortcut("n")
                Button("Toggle Source Inspector") { model.inspectorToggle += 1 }
                    .keyboardShortcut("i", modifiers: [.control, .command])
            }
        }

        Settings {
            LocalSettingsView(systemModel: container.systemModel, workspace: model)
                .task { await model.start() }
        }
    }
}
