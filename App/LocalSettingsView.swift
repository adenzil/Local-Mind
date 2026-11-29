import FoundationModels
import SwiftUI
import UniformTypeIdentifiers

struct LocalSettingsView: View {
    let systemModel: SystemLanguageModel
    let workspace: WorkspaceModel
    @State private var pickingModel = false
    @State private var confirmingRemoval = false
    @State private var confirmingHistory = false
    @State private var confirmingLibrary = false

    var body: some View {
        Form {
            Section("Local AI") {
                LabeledContent("Apple Intelligence") {
                    Text(modelStatus)
                }
            }
            Section("Semantic Search") {
                LabeledContent("Multilingual E5") {
                    if workspace.changingSemanticModel {
                        ProgressView().controlSize(.small).accessibilityLabel("Updating model")
                    } else {
                        Text(workspace.semanticReady ? "Ready" : "Keyword search available")
                    }
                }
                Text("Choose the local model folder listed in the project’s setup guide. Local Mind verifies and copies about 488 MB of files.")
                    .foregroundStyle(.secondary)
                if let notice = workspace.semanticNotice { Text(notice).foregroundStyle(.secondary) }
                HStack {
                    Button("Choose Model Folder…") { pickingModel = true }
                        .disabled(!workspace.isReady || workspace.changingSemanticModel)
                    if workspace.changingSemanticModel {
                        Button("Cancel", action: workspace.cancelModelSetup)
                    }
                    if workspace.semanticFilesPresent {
                        Button("Remove Model…") { confirmingRemoval = true }
                            .disabled(workspace.changingSemanticModel)
                    }
                }
            }
            Section("Storage") {
                LabeledContent("Local Mind storage") {
                    if let bytes = workspace.storageBytes {
                        Text(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
                    } else {
                        Text("Unavailable")
                    }
                }
                Button("Clear Chat History…") { confirmingHistory = true }
                    .disabled(!workspace.isReady || workspace.clearingData)
                    .confirmationDialog("Clear all saved chats?", isPresented: $confirmingHistory) {
                        Button("Clear History", role: .destructive, action: workspace.clearHistory)
                    } message: {
                        Text("This deletes saved questions, answers and citations from Local Mind.")
                    }
                Button("Clear Library…") { confirmingLibrary = true }
                    .disabled(!workspace.isReady || workspace.clearingData)
                    .confirmationDialog("Clear the Local Mind library?", isPresented: $confirmingLibrary) {
                        Button("Clear Library", role: .destructive, action: workspace.clearLibrary)
                    } message: {
                        Text("This deletes managed copies, indexes, watched folder settings and saved chats. Referenced originals stay on disk.")
                    }
                if workspace.clearingData { ProgressView("Clearing library…").controlSize(.small) }
                if let notice = workspace.notice { Text(notice).foregroundStyle(.secondary) }
            }
            Section("Privacy") {
                Text("Local Mind runs on this Mac without an account or analytics.")
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .task(id: workspace.semanticFilesPresent) { await workspace.updateStorageUsage() }
        .fileImporter(isPresented: $pickingModel, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let directory): workspace.installSemanticModel(from: directory)
            case .failure: workspace.semanticNotice = "Local Mind could not access the selected folder."
            }
        }
        .confirmationDialog("Remove the installed E5 model?", isPresented: $confirmingRemoval) {
            Button("Remove Model", role: .destructive, action: workspace.removeSemanticModel)
        } message: {
            Text("This removes the model files from Local Mind’s storage. Keyword search stays available.")
        }
    }

    private var modelStatus: LocalizedStringKey {
        switch systemModel.availability {
        case .available:
            "On-device model ready"
        case .unavailable(.deviceNotEligible):
            "Unavailable on this Mac"
        case .unavailable(.appleIntelligenceNotEnabled):
            "Turn on Apple Intelligence in System Settings"
        case .unavailable(.modelNotReady):
            "Check model setup in System Settings"
        case .unavailable:
            "On-device model unavailable"
        }
    }
}
