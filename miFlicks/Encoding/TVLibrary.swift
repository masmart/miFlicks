import AppKit
import Carbon

/// Uses the TV dictionary's "add" command. Opening the file for playback
/// wouldn't tell us whether the library accepted it.
enum TVLibrary {
    static let bundleID = "com.apple.TV"

    static func add(_ url: URL) async throws {
        try Task.checkCancellation()
        try await launchIfNeeded()
        try Task.checkCancellation()
        // TV may copy a large video before replying. Never block AppKit or
        // Swift's cooperative executor while waiting for the response.
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let reply = try addEvent(for: url).sendEvent(options: [.waitForReply, .canInteract], timeout: 600)
                    try confirm(reply)
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: failure(code: (error as NSError).code, fallback: error))
                }
            }
        }
    }

    @MainActor
    private static func launchIfNeeded() async throws {
        let workspace = NSWorkspace.shared
        guard let app = workspace.urlForApplication(withBundleIdentifier: bundleID) else {
            throw ExportFailure("The TV app is unavailable on this Mac.")
        }
        if NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            configuration.addsToRecentItems = false
            _ = try await workspace.openApplication(at: app, configuration: configuration)
        }
    }

    static func addEvent(for url: URL) -> NSAppleEventDescriptor {
        // TV.sdef defines hook/Add␠ with a list of files as the direct parameter.
        // Pass a typed file URL, including its sandbox grant, never script text.
        let event = NSAppleEventDescriptor(eventClass: 0x686f6f6b, eventID: 0x41646420,
                                           targetDescriptor: NSAppleEventDescriptor(bundleIdentifier: bundleID),
                                           returnID: AEReturnID(kAutoGenerateReturnID),
                                           transactionID: AETransactionID(kAnyTransactionID))
        let files = NSAppleEventDescriptor.list()
        files.insert(NSAppleEventDescriptor(fileURL: url), at: 1)
        event.setParam(files, forKeyword: AEKeyword(keyDirectObject))
        return event
    }

    static func confirm(_ reply: NSAppleEventDescriptor) throws {
        if let number = reply.paramDescriptor(forKeyword: AEKeyword(keyErrorNumber))?.int32Value, number != 0 {
            let message = reply.paramDescriptor(forKeyword: AEKeyword(keyErrorString))?.stringValue
            throw failure(code: Int(number), fallback: ExportFailure(message ?? "TV returned error \(number)."))
        }
        let result = reply.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))
        let track = result?.descriptorType == typeAEList ? result?.atIndex(1) : result
        guard track?.descriptorType == typeObjectSpecifier else {
            throw ExportFailure("TV did not confirm the import. Check your TV library before importing manually.")
        }
    }

    private static func failure(code: Int, fallback: Error) -> Error {
        switch code {
        case -1743, -1744, -10004:
            return ExportFailure("Allow miFlicks to control TV in System Settings → Privacy & Security → Automation.")
        case -1712:
            return ExportFailure("TV took too long to reply. Check your TV library before importing manually.")
        default:
            return fallback
        }
    }
}
