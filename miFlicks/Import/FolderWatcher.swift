import Foundation

/// Imports new videos from the chosen folders while miFlicks is open. Folders are checked
/// periodically, which also works on network volumes that don't send file events.
@MainActor
final class FolderWatcher {
    private unowned let workspace: Workspace
    private var settings: AppSettings { workspace.settings }
    private var open: [UUID: URL] = [:]
    private var previous: [UUID: [URL: FileStamp]] = [:]
    private var loop: Task<Void, Never>?

    init(_ workspace: Workspace) { self.workspace = workspace }

    func start(every interval: Duration = .seconds(5)) {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.scan()
                try? await Task.sleep(for: interval)
            }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
    }

    func scan() async {
        let folders = settings.values.watchFolders
        for (id, url) in open where !folders.contains(where: { $0.id == id }) {
            url.stopAccessingSecurityScopedResource()
            open[id] = nil
            previous[id] = nil
        }
        for entry in folders {
            // The queue can't change during an encode. Later scans pick the files up.
            guard !workspace.isEncoding else { return }
            guard let url = access(entry), (try? url.checkResourceIsReachable()) == true else {
                previous[entry.id] = nil
                continue
            }
            let found = await Task.detached(priority: .utility) {
                Workspace.videos(in: [url]).compactMap { file in FileStamp(file).map { (file, $0) } }
            }.value
            guard !workspace.isEncoding, settings.values.watchFolders.contains(where: { $0.id == entry.id }) else { continue }
            let key = entry.id.uuidString
            guard var known = settings.history[key] else {
                // Only files that arrive after the folder was added are new.
                settings.history[key] = Set(found.flatMap { Self.keys($0.0, $0.1, in: url) })
                ActivityLog.watch.write("Watching \(url.path). \(found.count) existing videos skipped.")
                continue
            }
            let last = previous[entry.id] ?? [:]
            // A download or copy in progress changes between two checks.
            let ready = found.filter { file, stamp in
                last[file] == stamp && known.isDisjoint(with: Self.keys(file, stamp, in: url))
            }
            previous[entry.id] = Dictionary(found, uniquingKeysWith: { first, _ in first })
            guard !ready.isEmpty else { continue }
            let ids = workspace.addWatched(ready.map { $0.0 })
            guard !ids.isEmpty else { continue }
            for (file, stamp) in ready {
                known.formUnion(Self.keys(file, stamp, in: url))
                ActivityLog.watch.write("Imported \(file.path)")
            }
            settings.history[key] = known
            if entry.start { workspace.automatic.formUnion(ids) }
        }
        workspace.startAutomaticItems()
    }

    /// An export saved inside a watched folder must never be imported again.
    func ignore(_ url: URL) {
        for (id, folder) in open {
            guard let stamp = FileStamp(url), Self.relativePath(url, in: folder) != nil else { continue }
            settings.history[id.uuidString, default: []].formUnion(Self.keys(url, stamp, in: folder))
        }
    }

    private func access(_ entry: WatchFolder) -> URL? {
        if let url = open[entry.id] { return url }
        guard let url = entry.folder.resolve() else { return nil }
        // Held while the folder is watched, because queued videos are read again later.
        _ = url.startAccessingSecurityScopedResource()
        open[entry.id] = url
        return url
    }

    private static func relativePath(_ file: URL, in folder: URL) -> String? {
        let root = folder.resolvingSymlinksInPath().path + "/"
        let path = file.resolvingSymlinksInPath().path
        return path.hasPrefix(root) ? String(path.dropFirst(root.count)) : nil
    }

    // The path survives a remount, the file number survives a rename.
    private static func keys(_ file: URL, _ stamp: FileStamp, in folder: URL) -> [String] {
        ["path|\(relativePath(file, in: folder) ?? file.path)|\(stamp.byteCount)", "file|\(stamp.historyKey)"]
    }
}

extension Workspace {
    @MainActor
    func startAutomaticItems() {
        let ready = automatic.intersection(pendingItems.map(\.id))
        automatic = ready
        guard !ready.isEmpty, canStart else { return }
        automatic = []
        beginEncoding(only: ready)
    }
}
