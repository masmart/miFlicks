import AVFoundation
import Carbon
import XCTest
@testable import miFlicks

final class EncodingTests: XCTestCase {
    private func localItem(_ ext: String = "mkv") async throws -> QueueItem {
        let url = try XCTUnwrap(Bundle(for: EncodingTests.self).url(forResource: "Dune.2021.720p", withExtension: ext))
        let item = QueueItem(.placeholder(for: url.lastPathComponent))
        item.sourceURL = url
        item.install(await FileInspection.read(url))
        return item
    }

    private func temporaryFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url
    }

    func testNamesAreSafeAndAlwaysM4V() {
        for (input, expected) in [
            ("Movie.MKV", "Movie.m4v"), ("movie.m4v.mp4", "movie.m4v"),
            ("Dune.2021.720p.M4V", "Dune.2021.720p.m4v"), (" .m4v ", "Video.m4v"),
            (" پله آخر ", "پله آخر.m4v"), ("", "Video.m4v")
        ] {
            XCTAssertEqual(M4VFile.name(input), expected)
        }
        let malicious = M4VFile.name("../../tmp/clip.mov")
        XCTAssertFalse(malicious.contains("/"))
        XCTAssertTrue(malicious.hasSuffix(".m4v"))
        XCTAssertLessThan(M4VFile.name(String(repeating: "ف", count: 300)).utf8.count, 255)
    }

    func testTitleAndQualityFollowChangesUntilPublished() {
        let film = QueueItem(.film)
        film.metadata.name = "American Sniper"
        film.output.preset = .fullHD
        XCTAssertEqual(film.exportFilename, "American Sniper (1080p HD).m4v")
        film.output.preset = .hdHEVC
        XCTAssertEqual(film.exportFilename, "American Sniper (720p HD).m4v")
        film.output.titleOverride = "پله آخر (1080p HD).m4v"
        XCTAssertEqual(film.exportFilename, "پله آخر (720p HD).m4v")
        film.output.titleOverride = nil
        film.metadata.name = "   "
        XCTAssertEqual(film.exportFilename, "F1 (720p HD).m4v")
        let episode = QueueItem(.episode)
        XCTAssertEqual(episode.exportFilename, "The Night Shift · S01E02 · First Light (1080p HD).m4v")
        XCTAssertEqual(M4VFile.quality(width: 1920, height: 800), "1080p HD")
        XCTAssertEqual(M4VFile.quality(width: 1080, height: 1920), "1080p HD")
        XCTAssertEqual(M4VFile.quality(width: 3840, height: 1600), "2160p UHD")
        XCTAssertNil(M4VFile.quality(width: 0, height: 0))
        let long = M4VFile.name(String(repeating: "ف", count: 300), quality: "1080p HD")
        XCTAssertTrue(long.hasSuffix(" (1080p HD).m4v"))
        XCTAssertLessThan(long.utf8.count, 255)
    }

    private func writableItem(in directory: URL) async throws -> QueueItem {
        let item = try await localItem()
        let url = directory.appendingPathComponent("miFlicks-test-\(UUID().uuidString).mkv")
        try FileManager.default.copyItem(at: XCTUnwrap(item.sourceURL), to: url)
        item.sourceURL = url
        item.metadata.name = "پله آخر"
        return item
    }

    func testPostExportOptionsAreIndependentAndUsePublishedFile() async throws {
        for delete in [false, true] {
            for send in [false, true] {
                let folder = try temporaryFolder()
                let item = try await writableItem(in: folder)
                let source = try XCTUnwrap(item.sourceURL)
                item.output.deleteSource = delete
                item.output.sendToTV = send
                let planned = item.exportFilename
                let collision = folder.appendingPathComponent(planned)
                try Data("keep".utf8).write(to: collision)
                let target = folder.appendingPathComponent("پله آخر (720p HD) (2).m4v")
                var sent: [URL] = []
                let trash = folder.appendingPathComponent("trashed.mkv")
                let actions = ExportActions(addToTV: { url in
                    XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
                    sent.append(url)
                }, moveToTrash: { url in
                    XCTAssertEqual(url.path, source.path)
                    XCTAssertTrue(FileManager.default.fileExists(atPath: target.path))
                    try FileManager.default.moveItem(at: url, to: trash)
                })
                let result = try await M4VEncoder.encode(XCTUnwrap(EncodingPlan(item)), in: folder, actions: actions) { _ in }
                XCTAssertEqual(result.url.path, target.path)
                XCTAssertEqual(sent, send ? [result.url] : [])
                XCTAssertEqual(result.addedToTV, send)
                XCTAssertEqual(result.sourceTrashed, delete)
                XCTAssertTrue(result.warnings.isEmpty, result.warnings.joined())
                XCTAssertEqual(FileManager.default.fileExists(atPath: source.path), !delete)
                XCTAssertEqual(FileManager.default.fileExists(atPath: trash.path), delete)
                XCTAssertEqual(try Data(contentsOf: collision), Data("keep".utf8))
                item.exportState = .completed(result)
                XCTAssertEqual(item.exportFilename, target.lastPathComponent)
                XCTAssertEqual(item.sourceTrashed, delete)
            }
        }
    }

    func testTrashOfDisposableOriginalAfterRealEncode() async throws {
        let folder = try temporaryFolder()
        let item = try await writableItem(in: folder)
        let original = try XCTUnwrap(item.sourceURL)
        item.output.deleteSource = true
        // Only move the unique copy. Remove this test's trash entry when accessible.
        var trashed: NSURL?
        let actions = ExportActions(moveToTrash: { url in
            guard url == original else { throw ExportFailure("Unexpected source") }
            try FileManager.default.trashItem(at: url, resultingItemURL: &trashed)
        })
        defer {
            if let trashURL = trashed as URL?, trashURL.lastPathComponent == original.lastPathComponent {
                try? FileManager.default.removeItem(at: trashURL)
            }
        }
        let result = try await M4VEncoder.encode(XCTUnwrap(EncodingPlan(item)), in: folder, actions: actions) { _ in }
        XCTAssertTrue(result.sourceTrashed, result.warnings.joined())
        XCTAssertFalse(FileManager.default.fileExists(atPath: original.path))
        let quality = try await M4VFile.validate(result.url, largeFile: true)
        XCTAssertEqual(quality, "720p HD")
    }

    func testFailuresBeforePublicationNeverTriggerActions() async throws {
        let folder = try temporaryFolder()
        let item = try await writableItem(in: folder)
        let original = try XCTUnwrap(item.sourceURL)
        let data = try Data(contentsOf: original)
        item.output.deleteSource = true
        item.output.sendToTV = true
        let actions = ExportActions(addToTV: { _ in XCTFail("Unpublished TV file") },
                                    moveToTrash: { _ in XCTFail("Premature deletion") })
        for badPlan in [true, false] {
            if badPlan { item.chapters[1].time = "invalid" } else { item.chapters = item.originalChapters }
            do {
                let destination = badPlan ? folder : original
                _ = try await M4VEncoder.encode(XCTUnwrap(EncodingPlan(item)), in: destination, actions: actions) { _ in }
                XCTFail("Expected a failed encode or publish")
            } catch {
                XCTAssertEqual(try Data(contentsOf: original), data)
            }
        }
    }

    func testFailedTVAndTrashRemainWarningsOnASavedOutput() async throws {
        let folder = try temporaryFolder()
        let item = try await writableItem(in: folder)
        item.output.deleteSource = true
        item.output.sendToTV = true
        let actions = ExportActions(addToTV: { _ in throw ExportFailure("TV denied") },
                                    moveToTrash: { _ in throw ExportFailure("No Trash") })
        let result = try await M4VEncoder.encode(XCTUnwrap(EncodingPlan(item)), in: folder, actions: actions) { _ in }
        XCTAssertFalse(result.addedToTV)
        XCTAssertFalse(result.sourceTrashed)
        XCTAssertEqual(result.warnings.count, 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.url.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(item.sourceURL).path))
    }

    func testSharedReplacedAndCancelledSourcesAreKept() async throws {
        let folder = try temporaryFolder()
        let item = try await writableItem(in: folder)
        item.output.deleteSource = true
        let shared = try XCTUnwrap(EncodingPlan(item, sharedSource: true))
        let actions = ExportActions(moveToTrash: { _ in XCTFail("Unsafe source deletion") })
        let saved = try await M4VEncoder.encode(shared, in: folder, actions: actions) { _ in }
        XCTAssertFalse(saved.sourceTrashed)
        XCTAssertTrue(saved.warnings.first?.contains("another queue entry") == true)
        let job = try XCTUnwrap(EncodingPlan(item))
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await actions.finish(ExportResult(url: saved.url), job: job)
        }
        let afterStop = await cancelled.value
        XCTAssertFalse(afterStop.sourceTrashed)
        XCTAssertTrue(afterStop.warnings.first?.contains("Stopped") == true)
        try Data("replacement".utf8).write(to: job.source, options: .atomic)
        let result = await actions.finish(ExportResult(url: saved.url), job: job)
        XCTAssertFalse(result.sourceTrashed)
        XCTAssertTrue(result.warnings.first?.contains("identity") == true)
        XCTAssertEqual(try Data(contentsOf: job.source), Data("replacement".utf8))
    }

    func testTVAddEventAndReplyHandling() throws {
        let url = URL(fileURLWithPath: "/tmp/آزمایش \"title\" (1080p HD).m4v")
        let event = TVLibrary.addEvent(for: url)
        XCTAssertEqual(event.eventClass, 0x686f6f6b)
        XCTAssertEqual(event.eventID, 0x41646420)
        let list = try XCTUnwrap(event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject)))
        XCTAssertEqual(list.numberOfItems, 1)
        XCTAssertEqual(list.atIndex(1)?.fileURLValue?.path, url.path)
        XCTAssertNotNil(Bundle.main.object(forInfoDictionaryKey: "NSAppleEventsUsageDescription"))
        XCTAssertThrowsError(try TVLibrary.confirm(event))
        event.setParam(NSAppleEventDescriptor(int32: -1743), forKeyword: AEKeyword(keyErrorNumber))
        XCTAssertThrowsError(try TVLibrary.confirm(event)) { error in
            XCTAssertTrue(error.localizedDescription.contains("Automation"))
        }
        let reply = TVLibrary.addEvent(for: url)
        let track = try XCTUnwrap(NSAppleEventDescriptor(descriptorType: DescType(typeObjectSpecifier),
                                                       data: NSAppleEventDescriptor.record().data))
        reply.setParam(track, forKeyword: AEKeyword(keyDirectObject))
        XCTAssertNoThrow(try TVLibrary.confirm(reply))
        let tracks = NSAppleEventDescriptor.list()
        tracks.insert(track, at: 1)
        reply.setParam(tracks, forKeyword: AEKeyword(keyDirectObject))
        XCTAssertNoThrow(try TVLibrary.confirm(reply))
    }

    func testEveryPresetForcesM4VContainer() async throws {
        let item = try await localItem()
        let folder = try temporaryFolder()
        let tags = folder.appendingPathComponent("meta.txt")
        let out = folder.appendingPathComponent("movie.m4v")
        for preset in VideoPreset.allCases {
            item.output.preset = preset
            let plan = try XCTUnwrap(EncodingPlan(item))
            let args = try plan.arguments(tags: tags, cover: nil, target: out)
            XCTAssertEqual(Array(args.suffix(5)), ["-f", "mp4", "-brand", "M4V ", out.path])
            XCTAssertTrue(args.contains("fd:"))
            XCTAssertFalse(args.contains(plan.source.path))
            let codec = preset.codec(for: try XCTUnwrap(item.original.video))
            let encoder = preset == .metadata ? "copy" : (codec == "HEVC" ? "libx265" : "libx264")
            XCTAssertTrue(args.contains(encoder), preset.rawValue)
            XCTAssertThrowsError(try plan.arguments(tags: tags, cover: nil, target: tags))
        }
    }

    func testTrackRemovalDoesNotRenumberInputsAndChaptersAreValidated() async throws {
        let item = try await localItem()
        let first = try XCTUnwrap(item.tracks.first)
        item.removeTrack(id: first.id)
        item.fastStart = true
        item.chapters[0].title = "First #1\n[CHAPTER]\nA=B"
        let job = try XCTUnwrap(EncodingPlan(item))
        let tags = try job.metadataDocument()
        XCTAssertTrue(tags.contains("First \\#1\\\n[CHAPTER]\\\nA\\=B"))
        let args = try job.arguments(tags: URL(fileURLWithPath: "/tmp/meta"), cover: nil,
                                     target: URL(fileURLWithPath: "/tmp/test.m4v"))
        XCTAssertFalse(args.contains("0:a:0"))
        XCTAssertTrue(args.contains("0:a:1"))
        XCTAssertTrue(args.contains("language=fas"))
        XCTAssertTrue(args.contains("0:s:0"))
        XCTAssertTrue(args.contains("+faststart"))
        for bad in ["00:00:00.000", "00:60:00.000", "00:00:02.500", "", "-1"] {
            item.chapters[1].time = bad
            let invalid = try XCTUnwrap(EncodingPlan(item))
            XCTAssertThrowsError(try invalid.metadataDocument())
        }
    }

    func testPublishingProtectsOriginalAndCollisions() throws {
        let dir = try temporaryFolder()
        let original = dir.appendingPathComponent("Video.m4v")
        try Data("source".utf8).write(to: original)
        for number in 2...3 {
            let staged = dir.appendingPathComponent("staged.m4v")
            try Data("complete".utf8).write(to: staged)
            let result = try M4VFile.publish(staged, in: dir, filename: "Video.MOV")
            XCTAssertEqual(result.lastPathComponent, "Video (\(number)).m4v")
            XCTAssertEqual(try Data(contentsOf: result), Data("complete".utf8))
        }
        XCTAssertEqual(try Data(contentsOf: original), Data("source".utf8))
    }

    func testRenamingAnMP4IsNotAnExport() async throws {
        let item = try await localItem("mp4")
        let original = try XCTUnwrap(item.sourceURL)
        let fake = try temporaryFolder().appendingPathComponent("fake.m4v")
        try FileManager.default.copyItem(at: original, to: fake)
        do {
            try await M4VFile.validate(fake, largeFile: true)
            XCTFail("An isom file was accepted")
        } catch is ExportFailure {}
    }

    @MainActor
    func testFailureContinuesAndCompletedItemsStaySavedUntilEdited() async throws {
        let queue = Workspace()
        let folder = try temporaryFolder()
        queue.insert([.placeholder(for: "bad.mkv"), .film, .placeholder(for: "good.mkv")])
        let first = queue.items[0]
        let last = queue.items[2]
        first.sourceURL = folder.appendingPathComponent("bad.mkv")
        last.sourceURL = folder.appendingPathComponent("good.mkv")
        queue.startEncoding(destinations: [first.id: folder, last.id: folder]) { job, directory, progress in
            if job.source.lastPathComponent == "bad.mkv" { throw ExportFailure("Unreadable input") }
            progress(0.5)
            return ExportResult(url: directory.appendingPathComponent(M4VFile.name(job.exportTitle)))
        }
        await queue.encodingTask?.value
        XCTAssertEqual(first.exportState, .failed("Unreadable input"))
        XCTAssertTrue(last.exportState.saved)
        XCTAssertEqual(queue.pendingItems.map(\.id), [first.id])
        last.metadata.name = "Revised"
        XCTAssertEqual(queue.pendingItems.map(\.id), [first.id, last.id])
    }

    func testEncodeFixturesWithRealHelper() async throws {
        let tool = try XCTUnwrap(M4VEncoder.tool, "The app must include its own encoder")
        XCTAssertEqual(tool.deletingLastPathComponent(), Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers", isDirectory: true))
        let directory = try temporaryFolder()
        var expectedNames = Set<String>()
        var counts: [String: Int] = [:]
        for ext in ["mkv", "mp4"] {
            for (index, preset) in VideoPreset.allCases.enumerated() {
                let item = try await localItem(ext)
                item.output.preset = preset
                item.metadata.name = "A new title"
                item.metadata.artwork = .racing
                item.fastStart = index.isMultiple(of: 2)
                item.chapters[0].title = "صحنه اول"
                for index in item.tracks.indices {
                    item.tracks[index].enabled = item.tracks[index].language == "Persian"
                }
                let plan = try XCTUnwrap(EncodingPlan(item))
                let before = try Data(contentsOf: plan.source)
                let result = try await M4VEncoder.encode(plan, in: directory) { _ in }
                XCTAssertEqual(result.url.pathExtension, "m4v")
                XCTAssertTrue(result.warnings.isEmpty)
                let data = try Data(contentsOf: result.url)
                XCTAssertEqual(data.subdata(in: 4..<12), Data("ftypM4V ".utf8))
                XCTAssertTrue(data.range(of: Data("covr".utf8)) != nil)
                let file = await FileInspection.read(result.url)
                XCTAssertEqual(file.videoStream?.codec, preset.codec(for: try XCTUnwrap(item.original.video)), preset.rawValue)
                XCTAssertEqual(file.videoStream?.height, preset.heightLimit == 480 ? 480 : 720, preset.rawValue)
                XCTAssertEqual(file.tags["title"], "A new title")
                XCTAssertEqual(file.chapters.map(\.title), ["صحنه اول", "پایان"])
                XCTAssertEqual(file.tracks.filter { $0.kind != .subtitle }.map(\.language), ["Persian"])
                XCTAssertEqual(file.tracks.filter { $0.kind == .subtitle }.map(\.language), ["Persian"])
                XCTAssertEqual(try Data(contentsOf: plan.source), before)
                let expected = preset.heightLimit == 480 ? "A new title (480p SD)" : "A new title (720p HD)"
                counts[expected, default: 0] += 1
                let number = counts[expected, default: 0]
                let suffix = number == 1 ? "" : " (\(number))"
                let filename = expected + suffix + ".m4v"
                XCTAssertEqual(result.url.lastPathComponent, filename)
                expectedNames.insert(filename)
            }
        }
        let results = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertEqual(Set(results), expectedNames)
    }
}
