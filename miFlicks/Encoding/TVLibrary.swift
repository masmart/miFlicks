import AppKit
import Carbon

/// Uses the TV dictionary's "add" command. Opening the file for playback
/// wouldn't tell us whether the library accepted it.
enum TVLibrary {
    static let bundleID = "com.apple.TV"

    static func add(_ url: URL) async throws -> URL? {
        try Task.checkCancellation()
        try await launchIfNeeded()
        try Task.checkCancellation()
        // TV may copy a large video before replying. Never block AppKit or
        // Swift's cooperative executor while waiting for the response.
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL?, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let reply = try addEvent(for: url).sendEvent(options: [.waitForReply, .canInteract], timeout: 600)
                    let track = try confirm(reply)
                    // A confirmed import may be a reference or a copy. Query
                    // the very track returned by TV, never a title search.
                    continuation.resume(returning: try? location(of: track))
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

    static func confirm(_ reply: NSAppleEventDescriptor) throws -> NSAppleEventDescriptor {
        if let number = reply.paramDescriptor(forKeyword: AEKeyword(keyErrorNumber))?.int32Value, number != 0 {
            let message = reply.paramDescriptor(forKeyword: AEKeyword(keyErrorString))?.stringValue
            throw failure(code: Int(number), fallback: ExportFailure(message ?? "TV returned error \(number)."))
        }
        let result = reply.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))
        let track = result?.descriptorType == typeAEList ? result?.atIndex(1) : result
        guard let track, track.descriptorType == typeObjectSpecifier else {
            throw ExportFailure("TV did not confirm the import. Check your TV library before importing manually.")
        }
        return track
    }

    static func locationEvent(for track: NSAppleEventDescriptor) throws -> NSAppleEventDescriptor {
        let property = NSAppleEventDescriptor.record()
        property.setDescriptor(NSAppleEventDescriptor(typeCode: OSType(typeProperty)), forKeyword: AEKeyword(keyAEDesiredClass))
        property.setDescriptor(NSAppleEventDescriptor(enumCode: OSType(formPropertyID)), forKeyword: AEKeyword(keyAEKeyForm))
        property.setDescriptor(NSAppleEventDescriptor(typeCode: 0x704c6f63), forKeyword: AEKeyword(keyAEKeyData)) // pLoc
        property.setDescriptor(track, forKeyword: AEKeyword(keyAEContainer))
        guard let reference = property.coerce(toDescriptorType: DescType(typeObjectSpecifier)) else {
            throw ExportFailure("Cannot resolve the TV track reference.")
        }
        let event = NSAppleEventDescriptor(eventClass: AEEventClass(kAECoreSuite), eventID: AEEventID(kAEGetData),
                                           targetDescriptor: NSAppleEventDescriptor(bundleIdentifier: bundleID),
                                           returnID: AEReturnID(kAutoGenerateReturnID),
                                           transactionID: AETransactionID(kAnyTransactionID))
        event.setParam(reference, forKeyword: AEKeyword(keyDirectObject))
        return event
    }

    private static func location(of track: NSAppleEventDescriptor) throws -> URL? {
        let reply = try locationEvent(for: track).sendEvent(options: [.waitForReply], timeout: 30)
        let value = reply.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))
        return value?.fileURLValue ?? value?.coerce(toDescriptorType: DescType(typeFileURL))?.fileURLValue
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
