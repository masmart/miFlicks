import AppKit
import SwiftUI
import UniformTypeIdentifiers

@main
struct MiFlicksApp: App {
    @NSApplicationDelegateAdaptor(QueueApplicationDelegate.self) private var appDelegate
    @Environment(\.openWindow) private var openWindow
    @State private var workspace = Workspace.atLaunch()

    var body: some Scene {
        Window("miFlicks", id: "queue") {
            WorkspaceView(workspace: workspace)
                .preferredColorScheme(.light)
                .onAppear {
                    appDelegate.workspace = workspace
                    appDelegate.reopenQueue = { [openWindow] in openWindow(id: "queue") }
                }
                .environment(\.catalog, workspace.connection.catalog)
                .task {
                    if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
                        await workspace.connection.restore()
                    }
                }
        }
        .defaultSize(width: Layout.width, height: Layout.height)
        .windowResizability(.contentMinSize)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Add Files…") { workspace.chooseFiles() }
                    .keyboardShortcut("o")
                    .disabled(workspace.isEncoding)
                Button("Add TV Sample") { workspace.stage([.episode]) }
                    .disabled(workspace.isEncoding)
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
                Button(workspace.isEncoding ? "Stop Encoding" : "Start Encoding") {
                    workspace.toggleEncoding()
                }
                .disabled(!workspace.canToggle)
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
                    .disabled(workspace.items.isEmpty || workspace.isEncoding)
            }
        }
        Settings {
            MetadataSettings(connection: workspace.connection)
        }
    }
}

@MainActor
final class QueueApplicationDelegate: NSObject, NSApplicationDelegate {
    weak var workspace: Workspace?
    var reopenQueue: (() -> Void)?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let workspace, workspace.isEncoding || workspace.hasUnsavedVideos else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = workspace.isEncoding ? "Stop encoding and quit miFlicks?" : "miFlicks has unsaved videos."
        alert.informativeText = workspace.isEncoding
            ? "Unfinished work will stop. Completed M4V files and any sources already moved to Trash will stay where they are."
            : "All unsaved changes will be lost.\nDo you still want to quit?"
        alert.alertStyle = .warning
        let keep = alert.addButton(withTitle: "Don't Quit")
        let quit = alert.addButton(withTitle: "Quit")
        keep.keyEquivalent = "\r"
        quit.keyEquivalent = ""
        if let window = sender.mainWindow, window.isVisible, window.attachedSheet == nil {
            alert.beginSheetModal(for: window) { response in
                guard response == .alertSecondButtonReturn else {
                    sender.reply(toApplicationShouldTerminate: false)
                    return
                }
                Task { @MainActor in
                    await workspace.cancelAndWait()
                    sender.reply(toApplicationShouldTerminate: true)
                }
            }
            return .terminateLater
        }
        if alert.runModal() == .alertSecondButtonReturn {
            guard workspace.isEncoding else { return .terminateNow }
            Task { @MainActor in
                await workspace.cancelAndWait()
                sender.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater
        }

        // Closing the last window may trigger termination after it has left the screen.
        // Recreate that scene against the same workspace if the user declines.
        if !sender.windows.contains(where: { $0.canBecomeMain && ($0.isVisible || $0.isMiniaturized) }) {
            DispatchQueue.main.async { [weak self] in self?.reopenQueue?() }
        }
        return .terminateCancel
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
        panel.message = "Read chapters and tracks locally. Automatic lookup searches by title. Importing leaves your files unchanged."
        panel.prompt = "Add"
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = Self.videoTypes.compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK else { return }
        _ = accept(panel.urls)
    }

    @MainActor
    func accept(_ urls: [URL]) -> Bool {
        let videos = urls.filter { $0.isFileURL && Self.videoTypes.contains($0.pathExtension.lowercased()) }
        guard !videos.isEmpty, !isEncoding else { return false }
        stageInputs(videos.map { (VideoDraft.placeholder(for: $0.lastPathComponent), $0) })
        return true
    }

    @MainActor
    func stage(_ drafts: [VideoDraft]) {
        stageInputs(drafts.map { ($0, nil) })
    }

    @MainActor
    private func stageInputs(_ inputs: [(draft: VideoDraft, url: URL?)]) {
        let ids = insert(inputs.map { $0.draft }, loading: true)
        guard !ids.isEmpty else { return }
        // Limit concurrent lookups within a Finder drop without blocking the first selection.
        var lanes = [Task<Void, Never>?](repeating: nil, count: 3)
        for (offset, item) in items.suffix(ids.count).enumerated() {
            let url = inputs[offset].url
            item.sourceURL = url
            let lane = offset % lanes.count
            let prior = lanes[lane]
            let task = Task<Void, Never> { @MainActor [weak self, weak item] in
                await prior?.value
                guard let self, let item, !Task.isCancelled else { return }
                defer {
                    item.lookupTask = nil
                    item.identifying = false
                    if item.loading { self.finishLoading([item.id]) }
                }
                guard let url else {
                    try? await Task.sleep(for: .milliseconds(850))
                    return
                }
                async let local = FileInspection.read(url)
                if !self.connection.loaded { await self.connection.restore() }
                guard !Task.isCancelled else { return }
                let catalog = self.connection.catalog
                let draft = item.original
                let automatic = !catalog.isDemo && catalog.preferences.automatic
                async let online = Self.lookup(draft, using: automatic ? catalog : nil)
                let file = await local
                guard !Task.isCancelled else { return }
                item.install(file)
                item.identifying = automatic
                self.finishLoading([item.id])
                guard automatic else {
                    item.lookupMessage = self.connection.errorMessage
                    return
                }
                // Chapters and tracks are editable while the catalog is responding.
                // A manual metadata edit, queue removal or provider change takes priority.
                let baseline = item.metadata
                guard let result = await online, !Task.isCancelled,
                      self.connection.catalog.revision == catalog.revision,
                      item.metadata == baseline else { return }
                switch result {
                case .success(var info):
                    info.keepFileFields(from: baseline)
                    // A title-only match should not erase people already embedded in this file.
                    for (role, names) in baseline.people where info.people[role]?.isEmpty != false {
                        info.people[role] = names
                    }
                    item.metadata = info
                case .failure(let error):
                    item.lookupMessage = error.localizedDescription
                }
            }
            item.lookupTask = task
            lanes[lane] = task
        }
    }

    // A provider failure belongs to this item. Waiting for the lane must never throw.
    private static func lookup(_ draft: VideoDraft, using catalog: Catalog?) async -> Result<Metadata, Error>? {
        guard let catalog else { return nil }
        do {
            return .success(try await catalog.identify(draft))
        } catch {
            return .failure(error)
        }
    }
}
