import SwiftUI

/// Pick, download and delete the speech and cleanup models.
struct ModelsTab: View {
    @Environment(ModelStore.self) private var store
    @Environment(SettingsStore.self) private var settings
    @State private var newRepoID = ""
    @State private var pendingWhisper: String?
    @State private var pendingLLM: String?
    @State private var diskUsage: Int64 = 0

    var body: some View {
        Form {
            Section("Speech Model (Whisper)") {
                ForEach(store.catalog.whisper) { model in
                    row(model, selected: settings.whisperModelID == model.id) { select(model) }
                }
            }

            Section("Cleanup Model (LLM)") {
                SelectableRow(selected: settings.llmModelID == nil, action: { settings.llmModelID = nil }) {
                    VStack(alignment: .leading) {
                        Text("None, raw text only")
                        Text("Pastes exactly what Whisper heard").font(.caption).foregroundStyle(.secondary)
                    }
                }
                ForEach(store.llmModels) { model in
                    row(model, selected: settings.llmModelID == model.id) { select(model) }
                }
                HStack {
                    TextField("Add model", text: $newRepoID, prompt: Text("mlx-community/…"))
                        .onSubmit(addModel)
                    Button("Add", action: addModel)
                        .disabled(!newRepoID.contains("/"))
                }
            }

            Section {
                LabeledContent("Disk used by models", value: diskUsage.formatted(.byteCount(style: .file)))
                Button("Show in Finder") {
                    try? FileManager.default.createDirectory(at: store.baseDir, withIntermediateDirectories: true)
                    NSWorkspace.shared.activateFileViewerSelecting([store.baseDir])
                }
            }
        }
        .formStyle(.grouped)
        .task(id: store.states) {
            diskUsage = store.diskUsage()
            // A model picked before it was downloaded becomes active once ready.
            if let id = pendingWhisper, let m = store.model(id: id), store.isReady(m) { settings.whisperModelID = id; pendingWhisper = nil }
            if let id = pendingLLM, let m = store.model(id: id), store.isReady(m) { settings.llmModelID = id; pendingLLM = nil }
        }
    }

    private func row(_ model: CatalogModel, selected: Bool, onSelect: @escaping () -> Void) -> some View {
        SelectableRow(selected: selected, action: onSelect) {
            VStack(alignment: .leading) {
                Text(model.name)
                Text(model.subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            switch store.state(of: model) {
            case .notDownloaded:
                Button("Download") { store.download(model) }
            case .downloading(let fraction):
                ProgressView(value: fraction).frame(width: 100)
                Button("Cancel") { store.cancel(model) }
            case .ready where selected:
                Text("Active").foregroundStyle(.secondary)
            case .ready:
                Button("Delete", role: .destructive) { delete(model) }
            case .failed(let message):
                Text(message).font(.caption).foregroundStyle(.red).lineLimit(2)
                Button("Retry") { store.download(model) }
            }
        }
    }

    private func select(_ model: CatalogModel) {
        guard store.isReady(model) else {
            if model.kind == .whisper { pendingWhisper = model.id } else { pendingLLM = model.id }
            store.download(model)
            return
        }
        if model.kind == .whisper { settings.whisperModelID = model.id } else { settings.llmModelID = model.id }
    }

    private func delete(_ model: CatalogModel) {
        if model.kind == .llm, settings.customLLMIDs.contains(model.id) {
            store.removeCustomLLM(model)
            settings.customLLMIDs.removeAll { $0 == model.id }
        } else {
            store.delete(model)
        }
    }

    private func addModel() {
        let id = newRepoID.trimmingCharacters(in: .whitespaces)
        guard id.contains("/") else { return }
        let model = store.addCustomLLM(id)
        if !settings.customLLMIDs.contains(id) { settings.customLLMIDs.append(id) }
        newRepoID = ""
        select(model)
    }
}

extension CatalogModel {
    /// "about 488 MB · Recommended balance…", shown under the model name.
    var subtitle: String {
        let size = approxMB > 0 ? "about \((Int64(approxMB) * 1_000_000).formatted(.byteCount(style: .file))) · " : ""
        return size + note
    }
}

/// A form row with a radio-style selection indicator on the left.
private struct SelectableRow<Content: View>: View {
    var selected: Bool
    var action: () -> Void
    @ViewBuilder var content: Content

    var body: some View {
        HStack {
            Button(action: action) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(selected ? Color.accentColor : .secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(selected ? "Selected" : "Select")
            content
        }
    }
}
