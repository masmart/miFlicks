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
                    if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil, workspace.watcher == nil {
                        workspace.watcher = FolderWatcher(workspace)
                        workspace.watcher?.start()
                    }
                    appDelegate.reopenQueue = { [openWindow] in openWindow(id: "queue") }
                }
                .environment(\.catalog, workspace.connection.catalog)
                .environment(\.settings, workspace.settings)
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
            SettingsWindow(workspace: workspace)
        }
    }
}

@MainActor
final class QueueApplicationDelegate: NSObject, NSApplicationDelegate {
    weak var workspace: Workspace?
    var reopenQueue: (() -> Void)?

    // Watch folders only work while the app is open, so closing the window keeps it running.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        workspace?.settings.values.watchFolders.isEmpty ?? true
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { reopenQueue?() }
        return true
    }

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
        let testing = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        let model = Workspace(settings: AppSettings(defaults: testing ? nil : .standard))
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
        panel.message = "Choose videos or folders. Read chapters and tracks locally. Automatic lookup searches by title. Importing leaves your files unchanged."
        panel.prompt = "Add"
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = Self.videoTypes.compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK else { return }
        _ = accept(panel.urls)
    }

    @MainActor
    func accept(_ urls: [URL]) -> Bool {
        guard !isEncoding else { return false }
        let folders = urls.filter { Self.isFolder($0) }
        let videos = urls.filter { !folders.contains($0) && Self.isVideo($0) }
        guard !videos.isEmpty || !folders.isEmpty else { return false }
        if !videos.isEmpty { stageFiles(videos) }
        if !folders.isEmpty {
            Task { await acceptFolders(folders, skipping: videos) }
        }
        return true
    }

    @MainActor
    func acceptFolders(_ folders: [URL], skipping known: [URL] = []) async {
        // The sandbox grant belongs to the folder, not to the files inside it. Keep it for
        // this session because queued videos are read again when they are encoded.
        for folder in folders { _ = folder.startAccessingSecurityScopedResource() }
        let found = await Task.detached(priority: .userInitiated) { Self.videos(in: folders) }.value
        let existing = Set(known.map(\.standardizedFileURL))
        let videos = found.filter { !existing.contains($0.standardizedFileURL) }
        guard !videos.isEmpty else {
            if known.isEmpty { importMessage = "No videos were found in this folder." }
            return
        }
        guard !isEncoding else {
            importMessage = "Encoding started before the folder was scanned. Add it again when encoding ends."
            return
        }
        stageFiles(videos)
    }

    @MainActor
    @discardableResult
    private func stageFiles(_ videos: [URL]) -> [UUID] {
        for video in videos { ActivityLog.app.write("Added \(video.path)") }
        return stageInputs(videos.map { (VideoDraft.placeholder(for: $0.lastPathComponent), $0) })
    }

    @MainActor
    func addWatched(_ videos: [URL]) -> [UUID] { stageFiles(videos) }

    private static func isVideo(_ url: URL) -> Bool {
        url.isFileURL && videoTypes.contains(url.pathExtension.lowercased())
    }

    private static func isFolder(_ url: URL) -> Bool {
        guard url.isFileURL, let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]) else { return false }
        return values.isDirectory == true && values.isPackage != true
    }

    /// Releases often include a short clip named "sample". A large file is a real film with that title.
    private static func isSample(_ path: ArraySlice<String>, size: Int) -> Bool {
        size < 300_000_000 && path.contains {
            $0.range(of: #"(?i)(?<![a-z])samples?(?![a-z])"#, options: .regularExpression) != nil
        }
    }

    /// Every video below the folders, in Finder's name order. Hidden files, packages, links and samples are skipped.
    static func videos(in folders: [URL]) -> [URL] {
        var seen = Set<URL>()
        var result: [URL] = []
        for folder in folders {
            let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                                                       options: [.skipsHiddenFiles, .skipsPackageDescendants])
            var videos: [URL] = []
            let depth = folder.standardizedFileURL.pathComponents.count
            while let url = files?.nextObject() as? URL {
                guard isVideo(url), let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                      values.isRegularFile == true,
                      !isSample(url.standardizedFileURL.pathComponents.dropFirst(depth), size: values.fileSize ?? 0),
                      seen.insert(url.standardizedFileURL).inserted else { continue }
                videos.append(url)
            }
            result += videos.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        }
        return result
    }

    @MainActor
    func stage(_ drafts: [VideoDraft]) {
        stageInputs(drafts.map { ($0, nil) })
    }

    @MainActor
    @discardableResult
    private func stageInputs(_ inputs: [(draft: VideoDraft, url: URL?)]) -> [UUID] {
        let ids = insert(inputs.map { $0.draft }, loading: true)
        guard !ids.isEmpty else { return [] }
        // Limit concurrent lookups within a Finder drop without blocking the first selection.
        var lanes = [Task<Void, Never>?](repeating: nil, count: 3)
        for (offset, item) in items.suffix(ids.count).enumerated() {
            let url = inputs[offset].url
            item.sourceURL = url
            if url != nil {
                item.output = settings.defaultOutput
                item.fastStart = settings.values.optimize
            }
            let rules = settings
            item.metadataUpdated = { RuleEngine.run(.metadata, on: $0, settings: rules) }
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
                let file = await FileInspection.read(url)
                guard !Task.isCancelled else { return }
                if !self.connection.loaded { await self.connection.restore() }
                guard !Task.isCancelled else { return }
                let catalog = self.connection.catalog
                let automatic = !catalog.isDemo && catalog.preferences.automatic
                item.install(file)
                RuleEngine.load(item, settings: rules)
                item.identifying = automatic
                self.finishLoading([item.id])
                guard automatic else {
                    item.lookupMessage = self.connection.errorMessage
                    return
                }
                // Chapters and tracks are editable while the catalog is responding.
                // A manual metadata edit, queue removal or provider change takes priority.
                let baseline = item.metadata
                var draft = item.original
                draft.metadata = baseline
                draft.search = item.searchHint
                guard let result = await Self.lookup(draft, using: catalog), !Task.isCancelled,
                      self.connection.catalog.revision == catalog.revision,
                      item.metadata == baseline else { return }
                switch result {
                case .success(var info):
                    info.keepFileFields(from: baseline)
                    // A title-only match should not erase people already embedded in this file.
                    for (role, names) in baseline.people where info.people[role]?.isEmpty != false {
                        info.people[role] = names
                    }
                    info.preferArtwork(wide: item.prefersWideArtwork)
                    item.metadata = info
                    item.metadataUpdated?(item)
                case .failure(let error):
                    item.lookupMessage = error.localizedDescription
                }
            }
            item.lookupTask = task
            lanes[lane] = task
        }
        return ids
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
