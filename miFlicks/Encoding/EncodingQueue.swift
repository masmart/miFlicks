import Darwin
import Foundation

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
    /// The sandbox's NSHomeDirectory is the app container. Resolve the real
    /// Movies folder using the account record and the Movies entitlement.
    static var userMovies: URL? {
        var record = passwd()
        var result: UnsafeMutablePointer<passwd>?
        var buffer = [CChar](repeating: 0, count: max(16384, sysconf(_SC_GETPW_R_SIZE_MAX)))
        return buffer.withUnsafeMutableBufferPointer { bytes in
            guard getpwuid_r(getuid(), &record, bytes.baseAddress!, bytes.count, &result) == 0,
                  let home = result?.pointee.pw_dir else { return nil }
            return URL(fileURLWithPath: String(cString: home), isDirectory: true)
                .appendingPathComponent("Movies", isDirectory: true)
        }
    }

    func exportFolder(in movies: URL) -> URL {
        // TV may reference the imported file instead of making its own copy.
        // Such files must outlive the app and must never be in a temp directory.
        movies.appendingPathComponent(sendToTV ? "TV/miFlicks Imports" : "miFlicks", isDirectory: true)
    }

    /// Never fall back to another folder silently. The user expects the video in the one they chose.
    func destination(in movies: URL) throws -> URL {
        guard !sendToTV, let folder else { return exportFolder(in: movies) }
        guard let url = folder.resolve() else {
            throw ExportFailure("The destination “\(folder.name)” is not available. Connect its disk or choose another folder.")
        }
        return url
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
        beginEncoding()
    }

    @MainActor
    func beginEncoding(only ids: Set<UUID>? = nil) {
        guard canStart else { return }
        guard M4VEncoder.tool != nil else {
            encodingMessage = M4VEncoder.missingTool
            return
        }
        guard let movies = OutputOptions.userMovies else {
            encodingMessage = "Could not locate your Movies folder."
            return
        }
        startEncoding(in: movies, only: ids) { job, folder, progress in
            try await M4VEncoder.encode(job, in: folder, progress: progress)
        }
    }

    @MainActor
    func startEncoding(in movies: URL, only ids: Set<UUID>? = nil, encode: @escaping Encode) {
        guard canStart else { return }
        let items = pendingItems.filter { ids?.contains($0.id) ?? true }
        guard let first = items.first else { return }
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
                    let folder = try item.output.destination(in: movies)
                    var result = try await encode(job, folder) { [weak self] value in
                        Task { @MainActor [weak self] in
                            guard let self, self.currentID == id, !self.stopping else { return }
                            self.progress = min(1, max(self.progress ?? 0, value))
                        }
                    }
                    result = RuleEngine.finish(result, item: item, folder: folder, settings: self.settings)
                    self.watcher?.ignore(result.url)
                    ActivityLog.app.write("Saved \(result.url.path) " + result.warnings.joined(separator: " "))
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
                    ActivityLog.app.write("Failed \(job.source.path). \(error.localizedDescription)")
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
