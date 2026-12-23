import AppKit

enum ExportState: Equatable {
    case pending, encoding, cancelled
    case failed(String)
    case completed(ExportResult)

    var saved: Bool {
        if case .completed = self { return true }
        return false
    }
}

extension OutputOptions {
    @MainActor
    static func chooseFolder(startingAt suggestion: URL?, message: String) -> URL? {
        let panel = NSOpenPanel()
        panel.title = "M4V Output Folder"
        panel.message = message
        panel.prompt = "Use Folder"
        panel.directoryURL = suggestion
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        return panel.runModal() == .OK ? panel.url : nil
    }
}

extension Workspace {
    typealias Encode = (EncodingPlan, URL, @escaping @Sendable (Double) -> Void) async throws -> ExportResult

    @MainActor
    func toggleEncoding() {
        if isEncoding {
            stopEncoding()
            return
        }
        guard canStart else { return }
        guard M4VEncoder.tool != nil else {
            encodingMessage = M4VEncoder.missingTool
            return
        }
        // Ask for a directory grant once per destination in the batch. A file
        // selected for reading does not give the app write access to its siblings.
        var folders: [String: URL] = [:]
        var destinations: [UUID: URL] = [:]
        for item in pendingItems {
            guard let source = item.sourceURL else { continue }
            let target = item.output.destination
            let parent = source.deletingLastPathComponent()
            if let folder = item.output.customFolder {
                destinations[item.id] = folder
                continue
            }
            let key = target == "Source Folder" ? parent.path : target
            if let folder = folders[key] {
                destinations[item.id] = folder
                continue
            }
            let suggested: URL?
            if target == "Source Folder" {
                suggested = parent
            } else {
                let location: FileManager.SearchPathDirectory = target == "Desktop" ? .desktopDirectory : .moviesDirectory
                suggested = FileManager.default.urls(for: location, in: .userDomainMask).first
            }
            let message = target == "miFlicks Folder"
                ? "Choose or create your miFlicks folder. Existing files are kept."
                : "Confirm the \(target) destination for \(source.lastPathComponent). Existing files are kept."
            guard let folder = OutputOptions.chooseFolder(startingAt: suggested, message: message) else { return }
            destinations[item.id] = folder
            folders[key] = folder
        }
        startEncoding(destinations: destinations) { job, folder, progress in
            try await M4VEncoder.encode(job, in: folder, progress: progress)
        }
    }

    @MainActor
    func startEncoding(destinations: [UUID: URL], encode: @escaping Encode) {
        guard canStart else { return }
        let items = pendingItems
        guard let first = items.first, items.allSatisfy({ destinations[$0.id] != nil }) else { return }
        encodingMessage = nil
        batchCount = items.count
        position = 1
        currentID = first.id
        encodingTask = Task<Void, Never> { @MainActor in
            defer {
                self.currentID = nil
                self.progress = nil
                self.stopping = false
                self.encodingTask = nil
            }
            var issues: [String] = []
            for (index, item) in items.enumerated() {
                if Task.isCancelled { break }
                guard let folder = destinations[item.id] else { continue }
                let shared = item.output.deleteSource && self.items.contains { other in
                    guard other.id != item.id, !other.sourceTrashed else { return false }
                    if let lhs = item.sourceStamp, let rhs = other.sourceStamp, lhs.sameFile(as: rhs) { return true }
                    return item.sourceURL?.standardizedFileURL == other.sourceURL?.standardizedFileURL
                }
                guard let job = EncodingPlan(item, sharedSource: shared) else { continue }
                self.position = index + 1
                self.currentID = item.id
                self.progress = job.durationMS == nil ? nil : 0
                item.exportState = .encoding
                let id = item.id
                do {
                    let result = try await encode(job, folder) { [weak self] value in
                        Task { @MainActor [weak self] in
                            guard let self, self.currentID == id, !self.stopping else { return }
                            self.progress = min(1, max(self.progress ?? 0, value))
                        }
                    }
                    // If an outstanding inspector action changed the draft, keep it unsaved.
                    if item.exportState == .encoding { item.exportState = .completed(result) }
                    if !result.warnings.isEmpty {
                        issues.append(result.url.lastPathComponent + "\n" + result.warnings.joined(separator: "\n"))
                    }
                } catch {
                    if Task.isCancelled || error is CancellationError {
                        item.exportState = .cancelled
                        break
                    }
                    item.exportState = .failed(error.localizedDescription)
                    issues.append(job.source.lastPathComponent + "\n" + error.localizedDescription)
                }
            }
            if !issues.isEmpty && !Task.isCancelled {
                let other = issues.count > 3 ? "\n\nCheck the queue for \(issues.count - 3) more." : ""
                self.encodingMessage = issues.prefix(3).joined(separator: "\n\n") + other
            }
        }
    }

    @MainActor
    func stopEncoding() {
        guard isEncoding, !stopping else { return }
        stopping = true
        encodingTask?.cancel()
    }

    @MainActor
    func cancelAndWait() async {
        stopEncoding()
        await encodingTask?.value
    }
}
