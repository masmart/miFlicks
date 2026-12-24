import Darwin
import Foundation

/// Check the file itself, not just its name. Do not follow a replacement symlink
/// or rely on URL resource values cached at the time of import.
struct FileStamp: Equatable {
    private let device: dev_t
    private let inode: ino_t
    private let size: off_t
    private let seconds: Int
    private let nanoseconds: Int

    init?(_ url: URL) {
        guard url.isFileURL else { return nil }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        var info = stat()
        guard url.withUnsafeFileSystemRepresentation({ path in
            guard let path else { return false }
            return lstat(path, &info) == 0
        }), info.st_mode & S_IFMT == S_IFREG else { return nil }
        device = info.st_dev
        inode = info.st_ino
        size = info.st_size
        seconds = info.st_mtimespec.tv_sec
        nanoseconds = info.st_mtimespec.tv_nsec
    }

    var byteCount: Int64 { Int64(size) }
    var historyKey: String { "\(inode)|\(size)" }

    func sameFile(as other: FileStamp) -> Bool {
        device == other.device && inode == other.inode
    }

    /// Fast-start movies can have a playable header before all media bytes
    /// arrive. A preallocated copy can even have the right length already.
    func matchesCopy(_ copy: FileStamp, at destination: URL, of export: URL) throws -> Bool {
        guard size > 0, size == copy.size else { return false }
        let input = try FileHandle(forReadingFrom: export)
        defer { try? input.close() }
        let output = try FileHandle(forReadingFrom: destination)
        defer { try? output.close() }
        var remaining = size
        while remaining > 0 {
            try Task.checkCancellation()
            let count = Int(min(remaining, 1024 * 1024))
            let matches = try autoreleasepool {
                guard let bytes = try input.read(upToCount: count), bytes.count == count else { return false }
                return try output.read(upToCount: count) == bytes
            }
            guard matches else { return false }
            remaining -= off_t(count)
        }
        return true
    }
}

/// Both opt-in actions run while the input and destination grants are held.
/// Post-export failures are warnings on an existing M4V, never a request to
/// re-encode or overwrite it.
struct ExportActions {
    var addToTV: (URL) async throws -> TVLibrary.Track = TVLibrary.add
    var moveToTrash: (URL) throws -> Void = { url in
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }
    var tvPollAttempts = 21
    var tvPollInterval: Duration = .seconds(1)

    private func verifiedFile(for track: TVLibrary.Track, export: URL, published: FileStamp,
                              source: FileStamp?) async throws -> (URL, FileStamp) {
        let deadline = ContinuousClock.now + .seconds(30)
        var reason = "TV has not reported a local file for the imported track."
        var mismatched: FileStamp?
        for attempt in 0..<tvPollAttempts {
            if attempt > 0 { try await Task.sleep(for: tvPollInterval) }
            try Task.checkCancellation()
            guard ContinuousClock.now < deadline else { break }
            guard FileStamp(export) == published else {
                throw ExportFailure("The exported file changed while TV was importing it.")
            }
            do {
                guard let url = try await track.location() else {
                    reason = "TV has not reported a local file for the imported track."
                    continue
                }
                try Task.checkCancellation()
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                guard let stamp = FileStamp(url) else {
                    reason = "TV reported \(url.path), but miFlicks could not access it."
                    continue
                }
                if stamp == published { return (url, stamp) }
                guard !stamp.sameFile(as: published), source?.sameFile(as: stamp) != true,
                      url.standardizedFileURL != export.standardizedFileURL else {
                    reason = "TV returned a changed file or the original input."
                    continue
                }
                // Avoid rereading a large stalled copy until its size or timestamp changes.
                guard stamp != mismatched, try published.matchesCopy(stamp, at: url, of: export) else {
                    mismatched = stamp
                    reason = "The TV copy at \(url.path) is incomplete or differs from the export."
                    continue
                }
                guard FileStamp(url) == stamp else {
                    reason = "The TV copy was still changing."
                    continue
                }
                return (url, stamp)
            } catch let error as TVLibrary.PermissionDenied {
                throw error
            } catch let error as TVLibrary.SandboxDenied {
                throw error
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                reason = error.localizedDescription
            }
        }
        throw ExportFailure(reason)
    }

    func finish(_ export: ExportResult, job: EncodingPlan) async -> ExportResult {
        var result = export
        guard job.output.deleteSource || job.output.sendToTV else { return result }
        guard let published = FileStamp(export.url) else {
            result.warnings.append("Could not verify the saved file. No post-export actions were taken.")
            return result
        }
        var saved = published
        var granted: URL?
        defer { granted?.stopAccessingSecurityScopedResource() }
        if job.output.sendToTV {
            do {
                try Task.checkCancellation()
                let track = try await addToTV(export.url)
                result.addedToTV = true
                let (location, imported) = try await verifiedFile(for: track, export: export.url,
                                                                  published: published, source: job.sourceStamp)
                if location.startAccessingSecurityScopedResource() { granted = location }
                try Task.checkCancellation()
                guard FileStamp(location) == imported, FileStamp(export.url) == published else {
                    throw ExportFailure("A file changed during TV import.")
                }
                if !published.sameFile(as: imported) {
                    // The exported M4V was validated before publication. Only an
                    // identical, independent copy may replace it as the final file.
                    try FileManager.default.removeItem(at: export.url)
                    result.url = location
                    saved = imported
                }
            } catch {
                let status = result.addedToTV ? "TV accepted the video, but cleanup was skipped." : "TV import could not be confirmed."
                result.warnings.append("\(status) \(error.localizedDescription) M4V kept at \(export.url.path)")
                if job.output.deleteSource { result.warnings.append("The original was kept.") }
                return result
            }
        }
        guard job.output.deleteSource else { return result }
        guard !Task.isCancelled else {
            result.warnings.append("Stopped after saving the M4V. The source was kept.")
            return result
        }
        guard !job.sharedSource else {
            result.warnings.append("Source kept because another queue entry uses the same file.")
            return result
        }
        do {
            // Validate at the final destination too, including cross-volume copies.
            try await M4VFile.validate(result.url, largeFile: job.largeFile)
            guard let original = job.sourceStamp, !original.sameFile(as: saved),
                  FileStamp(result.url) == saved, FileStamp(job.source) == original else {
                result.warnings.append("Source kept because a file changed or its identity could not be verified.")
                return result
            }
            try Task.checkCancellation()
            try moveToTrash(job.source)
            result.sourceTrashed = true
        } catch {
            result.warnings.append("Source kept. Could not move it to Trash. \(error.localizedDescription)")
        }
        return result
    }
}
