import AppKit
import Foundation

/// Plain text history kept on this Mac. It lists files, results and errors, never credentials.
final class ActivityLog: @unchecked Sendable {
    static let app = ActivityLog("miFlicks")
    static let watch = ActivityLog("Watch Folder")

    private static let limit = 1_000_000
    private let name: String
    private let queue: DispatchQueue
    private let file: URL?

    private init(_ name: String) {
        self.name = name
        queue = DispatchQueue(label: "app.miflicks.log." + name)
        let testing = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        let folder = testing ? nil : FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        file = folder?.appendingPathComponent("miFlicks Logs/\(name).log")
    }

    func write(_ message: String) {
        guard let file else { return }
        let line = Date().formatted(.iso8601) + "  " + message.replacingOccurrences(of: "\n", with: " ") + "\n"
        queue.async {
            let manager = FileManager.default
            try? manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            var data = (try? Data(contentsOf: file)) ?? Data()
            if data.count > Self.limit { data = data.suffix(Self.limit / 2) }
            try? (data + Data(line.utf8)).write(to: file, options: .atomic)
        }
    }

    @MainActor
    func export() throws {
        let panel = NSSavePanel()
        panel.title = "Export Logs"
        panel.nameFieldStringValue = name + " Log.txt"
        panel.allowedContentTypes = [.plainText]
        guard panel.runModal() == .OK, let target = panel.url else { return }
        let text = queue.sync { file.flatMap { try? Data(contentsOf: $0) } } ?? Data()
        let header = "\(AppleMovieTags.encoder), \(ProcessInfo.processInfo.operatingSystemVersionString)\n\n"
        try (Data(header.utf8) + (text.isEmpty ? Data("No activity recorded.\n".utf8) : text)).write(to: target, options: .atomic)
    }
}
