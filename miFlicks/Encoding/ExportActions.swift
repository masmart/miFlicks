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

    func sameFile(as other: FileStamp) -> Bool {
        device == other.device && inode == other.inode
    }
}

/// Both opt-in actions run while the input and destination grants are held.
/// Post-export failures are warnings on an existing M4V, never a request to
/// re-encode or overwrite it.
struct ExportActions {
    var addToTV: (URL) async throws -> URL? = TVLibrary.add
    var moveToTrash: (URL) throws -> Void = { url in
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }

    func finish(_ export: ExportResult, job: EncodingPlan) async -> ExportResult {
        var result = export
        guard job.output.deleteSource || job.output.sendToTV else { return result }
        guard let published = FileStamp(export.url) else {
            result.warnings.append("Could not verify the saved file. No post-export actions were taken.")
            return result
        }
        var saved = published
        if job.output.sendToTV {
            do {
                try Task.checkCancellation()
                let location = try await addToTV(export.url)
                result.addedToTV = true
                guard let location, let imported = FileStamp(location) else {
                    throw ExportFailure("The TV library file could not be located.")
                }
                if !published.sameFile(as: imported) {
                    // Never unlink the only playable file if TV has "Copy files" off.
                    // Validate the copy and both identities before removing our staging file.
                    try await M4VFile.validate(location, largeFile: job.largeFile)
                    try Task.checkCancellation()
                    guard FileStamp(location) == imported, FileStamp(export.url) == published,
                          job.sourceStamp?.sameFile(as: imported) != true,
                          location.standardizedFileURL != export.url.standardizedFileURL else {
                        throw ExportFailure("The TV library file changed during import.")
                    }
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
