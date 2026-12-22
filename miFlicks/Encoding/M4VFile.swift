import AVFoundation
import Darwin
import Foundation

struct ExportFailure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

enum M4VFile {
    static func name(_ entry: String) -> String {
        var stem = entry.components(separatedBy: .controlCharacters).joined()
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: "\\", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let extensions = Workspace.videoTypes.union(["m4a", "flv", "vob", "mxf", "3gp", "m2v"])
        // Preserve dotted titles and episode numbers, but never stack movie extensions.
        while let dot = stem.lastIndex(of: "."), extensions.contains(stem[stem.index(after: dot)...].lowercased()) {
            stem = String(stem[..<dot]).trimmingCharacters(in: .whitespaces)
        }
        stem = stem.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        while stem.utf8.count > 230 { stem.removeLast() }
        return (stem.isEmpty ? "Video" : stem) + ".m4v"
    }

    static func validate(_ url: URL, largeFile: Bool) async throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let header = try handle.read(upToCount: 12)
        guard url.pathExtension == "m4v", let header, header.count == 12,
              header.dropFirst(4).elementsEqual("ftypM4V ".utf8) else {
            throw ExportFailure("The encoder did not produce an Apple M4V container.")
        }
        if !largeFile, try handle.seekToEnd() > UInt64(UInt32.max) {
            throw ExportFailure("The output exceeds 4 GB. Enable Large File Size Support in Tracks.")
        }
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        guard let video = tracks.first,
              let format = try await video.load(.formatDescriptions).first,
              [kCMVideoCodecType_H264, kCMVideoCodecType_HEVC].contains(CMFormatDescriptionGetMediaSubType(format)),
              try await video.load(.timeRange).duration.seconds > 0 else {
            throw ExportFailure("No valid H.264 or HEVC video was written. Check the source and preset.")
        }
    }

    /// The final name is first visible when a complete, validated file can be installed.
    /// RENAME_EXCL also protects the original and concurrent Finder changes.
    static func publish(_ temporary: URL, in directory: URL, filename: String) throws -> URL {
        let manager = FileManager.default
        let stem = String(name(filename).dropLast(4))
        var staging = temporary
        var externalFolder: URL?
        defer {
            if let externalFolder { try? manager.removeItem(at: externalFolder) }
        }
        var suffix = 1
        while suffix <= 10_000 {
            try Task.checkCancellation()
            let leaf = stem + (suffix == 1 ? "" : " (\(suffix))") + ".m4v"
            let target = directory.appendingPathComponent(leaf, isDirectory: false)
            let result = staging.withUnsafeFileSystemRepresentation { src in
                target.withUnsafeFileSystemRepresentation { dst -> Int32 in
                    guard let src, let dst else { return EINVAL }
                    return renamex_np(src, dst, UInt32(RENAME_EXCL)) == 0 ? 0 : errno
                }
            }
            switch result {
            case 0:
                return target
            case EEXIST, ENOTEMPTY, EISDIR:
                suffix += 1
            case EXDEV where externalFolder == nil:
                // A rename across devices would fail. Stage beside the final path on that volume.
                let folder = directory.appendingPathComponent(".miFlicks-\(UUID().uuidString)", isDirectory: true)
                try manager.createDirectory(at: folder, withIntermediateDirectories: false)
                externalFolder = folder
                staging = folder.appendingPathComponent("output.m4v")
                try copyAcrossVolumes(temporary, to: staging)
            default:
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(result),
                              userInfo: [NSFilePathErrorKey: target.path])
            }
        }
        throw ExportFailure("Too many files have this name. Choose a different filename.")
    }

    private static func copyAcrossVolumes(_ source: URL, to destination: URL) throws {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        try Data().write(to: destination, options: .withoutOverwriting)
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        while let data = try input.read(upToCount: 4 * 1024 * 1024), !data.isEmpty {
            try Task.checkCancellation()
            try output.write(contentsOf: data)
        }
        try output.synchronize()
    }
}
