import AppKit
import Carbon

/// Uses the TV dictionary's "add" command. Opening the file for playback
/// wouldn't tell us whether the library accepted it.
enum TVLibrary {
    static let bundleID = "com.apple.TV"
    private static let locationID: OSType = 0x704c6f63 // pLoc

    /// Only the read operation can be repeated after a successful Add.
    struct Track {
        let location: () async throws -> URL?
    }

    struct PermissionDenied: LocalizedError {
        var errorDescription: String? {
            "Allow miFlicks to control TV in System Settings → Privacy & Security → Automation."
        }
    }

    /// The app's own sandbox entitlements reject the event. System Settings can't fix this.
    struct SandboxDenied: LocalizedError {
        var errorDescription: String? {
            "The sandbox of this miFlicks build does not allow this TV request (-10004). Changing System Settings will not help."
        }
    }

    static func add(_ url: URL) async throws -> Track {
        try Task.checkCancellation()
        try await launchIfNeeded()
        try Task.checkCancellation()
        return try await importFile(url) { event, timeout in
            try event.sendEvent(options: [.waitForReply, .canInteract], timeout: timeout)
        }
    }

    typealias Send = (NSAppleEventDescriptor, TimeInterval) throws -> NSAppleEventDescriptor

    static func importFile(_ url: URL, send: @escaping Send) async throws -> Track {
        let track = try await background {
            try confirm(send(addEvent(for: url), 600))
        }
        return Track {
            try await background { try location(of: track, send: send) }
        }
    }

    // TV can take minutes to copy an export. Keep synchronous Apple events
    // off both the main thread and Swift's cooperative executor.
    private static func background<T>(_ work: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    continuation.resume(returning: try work())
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

    private static func value(in reply: NSAppleEventDescriptor) throws -> NSAppleEventDescriptor? {
        if let number = reply.paramDescriptor(forKeyword: AEKeyword(keyErrorNumber))?.int32Value, number != 0 {
            let message = reply.paramDescriptor(forKeyword: AEKeyword(keyErrorString))?.stringValue
            throw failure(code: Int(number), fallback: ExportFailure(message ?? "TV returned error \(number)."))
        }
        var result = reply.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))
        // A single import must be unambiguous. TV can wrap a property in a list too.
        while let list = result, list.descriptorType == typeAEList {
            guard list.numberOfItems == 1 else { return nil }
            result = list.atIndex(1)
        }
        return result
    }

    static func confirm(_ reply: NSAppleEventDescriptor) throws -> NSAppleEventDescriptor {
        guard let track = try value(in: reply), track.descriptorType == typeObjectSpecifier else {
            throw ExportFailure("TV did not confirm the import. Check your TV library before importing manually.")
        }
        return track
    }

    static func locationEvent(for track: NSAppleEventDescriptor,
                              propertyID: OSType = locationID) throws -> NSAppleEventDescriptor {
        let property = NSAppleEventDescriptor.record()
        property.setDescriptor(NSAppleEventDescriptor(typeCode: OSType(typeProperty)), forKeyword: AEKeyword(keyAEDesiredClass))
        property.setDescriptor(NSAppleEventDescriptor(enumCode: OSType(formPropertyID)), forKeyword: AEKeyword(keyAEKeyForm))
        property.setDescriptor(NSAppleEventDescriptor(typeCode: propertyID), forKeyword: AEKeyword(keyAEKeyData))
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

    // TV.sdef declares Add's result as a generic track, but pLoc belongs
    // to file tracks. Only specialize a unique ID in the original container.
    // A numeric playlist index could refer to a different file after filtering.
    private static func fileTrack(_ track: NSAppleEventDescriptor) -> NSAppleEventDescriptor? {
        guard track.forKeyword(AEKeyword(keyAEDesiredClass))?.typeCodeValue == 0x6354726b, // cTrk
              track.forKeyword(AEKeyword(keyAEKeyForm))?.enumCodeValue == OSType(formUniqueID),
              track.forKeyword(AEKeyword(keyAEKeyData)) != nil,
              let record = track.coerce(toDescriptorType: DescType(typeAERecord)) else { return nil }
        record.setDescriptor(NSAppleEventDescriptor(typeCode: 0x63466c54), // cFlT
                             forKeyword: AEKeyword(keyAEDesiredClass))
        return record.coerce(toDescriptorType: DescType(typeObjectSpecifier))
    }

    private static func location(of track: NSAppleEventDescriptor, send: Send) throws -> URL? {
        // Some TV versions expose location only in the track's properties.
        // All reads stay tied to the returned object, even for duplicate titles.
        var queries = [(track, locationID)]
        if let file = fileTrack(track) { queries.append((file, locationID)) }
        queries.append((track, OSType(pProperties)))
        var lastError: Error?
        for (reference, property) in queries {
            do {
                let reply = try send(locationEvent(for: reference, propertyID: property), 3)
                guard let result = try value(in: reply) else { continue }
                let descriptor = property == locationID ? result : result.forKeyword(AEKeyword(locationID))
                if let descriptor, let url = fileURL(from: descriptor) { return url }
            } catch {
                let code = (error as NSError).code
                let reason = failure(code: code, fallback: error)
                if reason is PermissionDenied || code == -1712 { throw reason }
                // Keep a sandbox refusal visible even if a later query fails differently.
                if !(lastError is SandboxDenied) { lastError = reason }
            }
        }
        if let lastError { throw lastError }
        return nil
    }

    static func fileURL(from value: NSAppleEventDescriptor) -> URL? {
        let url: URL?
        switch value.descriptorType {
        case DescType(typeUnicodeText), DescType(typeUTF8Text), DescType(typeChar):
            guard let text = value.stringValue else { return nil }
            url = text.hasPrefix("/") ? URL(fileURLWithPath: text) : URL(string: text)
        default:
            url = value.fileURLValue ?? value.coerce(toDescriptorType: DescType(typeFileURL))?.fileURLValue
        }
        guard let url, url.isFileURL, url.path.hasPrefix("/"),
              url.host == nil || url.host == "" || url.host == "localhost" else { return nil }
        // Resolve file-ID URLs before lstat. Preserve the sandbox grant on ordinary URLs.
        return (url as NSURL).isFileReferenceURL() ? (url as NSURL).filePathURL : url
    }

    private static func failure(code: Int, fallback: Error) -> Error {
        switch code {
        case -1743, -1744:
            return PermissionDenied()
        case -10004:
            return SandboxDenied()
        case -1712:
            return ExportFailure("TV took too long to reply. Check your TV library before importing manually.")
        default:
            return fallback
        }
    }
}
