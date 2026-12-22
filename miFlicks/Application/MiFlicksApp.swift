import AppKit
import SwiftUI
import UniformTypeIdentifiers

@main
struct MiFlicksApp: App {
    @State private var workspace = Workspace.atLaunch()

    var body: some Scene {
        Window("miFlicks", id: "queue") {
            WorkspaceView(workspace: workspace)
                .preferredColorScheme(.light)
        }
        .defaultSize(width: Layout.width, height: Layout.height)
        .windowResizability(.contentMinSize)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Add Files…") { workspace.chooseFiles() }
                    .keyboardShortcut("o")
                    .disabled(workspace.isPreviewing)
                Button("Add F1 Sample") { workspace.stage([.film]) }
                    .keyboardShortcut("o", modifiers: [.command, .shift])
                    .disabled(workspace.isPreviewing)
                Button("Add TV Sample") { workspace.stage([.episode]) }
                    .disabled(workspace.isPreviewing)
            }
            CommandGroup(after: .toolbar) {
                Button(workspace.inspectorVisible ? "Hide Inspector" : "Show Inspector") {
                    workspace.inspectorVisible.toggle()
                }
                .keyboardShortcut("i", modifiers: [.command, .option])
                Divider()
                ForEach(InspectorTab.allCases) { tab in
                    Button(tab.rawValue) { workspace.show(tab) }
                        .keyboardShortcut(tab.shortcut)
                }
            }
            CommandMenu("Controls") {
                Button(workspace.isPreviewing ? "Stop Preview" : "Start Preview") {
                    workspace.togglePreview()
                }
                .disabled(!workspace.canStart)
                .keyboardShortcut(.return)
                Divider()
                Button("Previous Video") { workspace.step(by: -1) }
                    .keyboardShortcut(.upArrow, modifiers: [.command, .option])
                Button("Next Video") { workspace.step(by: 1) }
                    .keyboardShortcut(.downArrow, modifiers: [.command, .option])
                Button("Remove from Queue") { workspace.removeSelection() }
                    .keyboardShortcut(.delete, modifiers: [.command])
                    .disabled(!workspace.canRemove)
                Button("Clear Queue") { workspace.clear() }
                    .disabled(workspace.items.isEmpty || workspace.isPreviewing)
            }
        }
    }
}

private extension InspectorTab {
    var shortcut: KeyEquivalent {
        switch self {
        case .settings: return "1"
        case .metadata: return "2"
        case .chapters: return "3"
        case .tracks: return "4"
        }
    }
}

extension Workspace {
    static func atLaunch(arguments: [String] = CommandLine.arguments) -> Workspace {
        let model = Workspace()
        if arguments.contains("--sample") { model.insert([.film]) }
        if let position = arguments.firstIndex(of: "--tab"), position + 1 < arguments.count,
           let tab = InspectorTab.allCases.first(where: { $0.rawValue.lowercased() == arguments[position + 1].lowercased() }) {
            model.show(tab)
        }
        return model
    }

    static let videoTypes = Set(["mp4", "m4v", "mov", "mkv", "avi", "webm", "mpg", "mpeg", "mts", "m2ts", "ts", "wmv"])

    @MainActor
    func chooseFiles() {
        let panel = NSOpenPanel()
        panel.title = "Add Videos to Queue"
        panel.message = "This preview uses the filenames only. Your videos stay unchanged."
        panel.prompt = "Add"
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = Self.videoTypes.compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK else { return }
        _ = accept(panel.urls)
    }

    @MainActor
    func accept(_ urls: [URL]) -> Bool {
        let drafts = urls.filter { $0.isFileURL && Self.videoTypes.contains($0.pathExtension.lowercased()) }
            .map { VideoDraft.placeholder(for: $0.lastPathComponent) }
        guard !drafts.isEmpty, !isPreviewing else { return false }
        stage(drafts)
        return true
    }

    @MainActor
    func stage(_ drafts: [VideoDraft]) {
        let ids = insert(drafts, loading: true)
        guard !ids.isEmpty else { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1050))
            self?.finishLoading(ids)
        }
    }

    func togglePreview() {
        guard canStart else { return }
        progress = isPreviewing ? nil : 0
    }
}
