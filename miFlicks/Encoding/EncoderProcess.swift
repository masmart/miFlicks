import Darwin
import Foundation

/// One child per encode. A dedicated queue drains FFmpeg's progress stream so the
/// main actor and Swift's cooperative executor never wait on a pipe or process.
final class EncoderProcess: @unchecked Sendable {
    private let lock = NSLock()
    private let process = Process()
    private var cancelled = false

    func run(tool: URL, source: URL, arguments: [String], durationMS: Int?, scratch: URL,
             report: URL? = nil, progress: @escaping @Sendable (Double) -> Void) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                DispatchQueue.global(qos: .userInitiated).async { [self] in
                    do {
                        try execute(tool: tool, source: source, arguments: arguments,
                                    durationMS: durationMS, scratch: scratch, report: report, progress: progress)
                        continuation.resume()
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            self.stop()
        }
        try Task.checkCancellation()
    }

    private func stop() {
        lock.withLock {
            cancelled = true
            guard process.isRunning else { return }
            process.terminate()
            DispatchQueue.global().asyncAfter(deadline: .now() + 3) { [self] in
                lock.withLock {
                    if process.isRunning { _ = kill(process.processIdentifier, SIGKILL) }
                }
            }
        }
    }

    private func execute(tool: URL, source: URL, arguments: [String], durationMS: Int?,
                         scratch: URL, report: URL?, progress: (Double) -> Void) throws {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        // Diagnostics are temporary unless the caller asks to read them.
        let log = report ?? scratch.appendingPathComponent("encoder-\(UUID().uuidString).log")
        try Data().write(to: log, options: .withoutOverwriting)
        defer { if report == nil { try? FileManager.default.removeItem(at: log) } }
        let diagnostics = try FileHandle(forWritingTo: log)
        defer { try? diagnostics.close() }
        let pipe = Pipe()
        try lock.withLock {
            guard !cancelled else { throw CancellationError() }
            process.executableURL = tool
            process.currentDirectoryURL = scratch
            process.arguments = arguments
            process.standardInput = input
            process.standardOutput = pipe
            process.standardError = diagnostics
            try process.run()
        }

        var pending = Data()
        var last: Double = 0
        while true {
            let bytes = pipe.fileHandleForReading.availableData
            if bytes.isEmpty { break }
            pending.append(bytes)
            while let end = pending.firstIndex(of: 10) {
                let line = String(decoding: pending[..<end], as: UTF8.self)
                pending.removeSubrange(...end)
                guard let durationMS, durationMS > 0, line.hasPrefix("out_time_us="),
                      let time = Double(line.dropFirst("out_time_us=".count)), time.isFinite else { continue }
                let fraction = min(0.99, time / (Double(durationMS) * 1000))
                if fraction > last {
                    last = fraction
                    progress(fraction)
                }
            }
        }
        process.waitUntilExit()
        if lock.withLock({ cancelled }) { throw CancellationError() }
        guard process.terminationReason == .exit, process.terminationStatus == 0 else {
            let reader = try FileHandle(forReadingFrom: log)
            defer { try? reader.close() }
            let data = try reader.read(upToCount: 2048) ?? Data()
            let detail = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw ExportFailure(detail.nonempty ?? "The encoder stopped before it finished. Check the source and available disk space.")
        }
    }
}
