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
                    return TVLibrary.Track { url }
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
        let actions = ExportActions(addToTV: { _ in XCTFail("Unpublished TV file"); throw ExportFailure("Not published") },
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

    func testFailedTVPreservesBothTheExportAndTheOriginal() async throws {
        let folder = try temporaryFolder()
        let item = try await writableItem(in: folder)
        item.output.deleteSource = true
        item.output.sendToTV = true
        let actions = ExportActions(addToTV: { _ in throw ExportFailure("TV denied") },
                                    moveToTrash: { _ in XCTFail("TV failed, must keep original") })
        let result = try await M4VEncoder.encode(XCTUnwrap(EncodingPlan(item)), in: folder, actions: actions) { _ in }
        XCTAssertFalse(result.addedToTV)
        XCTAssertFalse(result.sourceTrashed)
        XCTAssertEqual(result.warnings.count, 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.url.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(item.sourceURL).path))
    }

    func testAutomaticMoviesAndTVOnlyDestinations() async throws {
        let movies = try temporaryFolder()
        let manager = FileManager.default
        let item = try await localItem()
        let normal = item.output.exportFolder(in: movies)
        XCTAssertEqual(normal.path, movies.appendingPathComponent("miFlicks").path)
        XCTAssertEqual(OutputOptions.userMovies?.lastPathComponent, "Movies")
        XCTAssertFalse(try XCTUnwrap(OutputOptions.userMovies).path.contains("/Library/Containers/"))
        item.output.sendToTV = true
        let stage = item.output.exportFolder(in: movies)
        let libraryFile = movies.appendingPathComponent("TV Library.m4v")
        let actions = ExportActions(addToTV: { url in
            try manager.copyItem(at: url, to: libraryFile)
            return TVLibrary.Track { libraryFile }
        })
        let plan = try XCTUnwrap(EncodingPlan(item))
        let copied = try await M4VEncoder.encode(plan, in: stage, actions: actions) { _ in }
        XCTAssertTrue(copied.addedToTV)
        XCTAssertTrue(copied.warnings.isEmpty)
        XCTAssertEqual(copied.url, libraryFile)
        XCTAssertTrue(try manager.contentsOfDirectory(atPath: stage.path).isEmpty)
        XCTAssertFalse(manager.fileExists(atPath: normal.path))
        let reference = ExportActions(addToTV: { url in TVLibrary.Track { url } })
        let linked = try await M4VEncoder.encode(plan, in: stage, actions: reference) { _ in }
        XCTAssertTrue(linked.addedToTV)
        XCTAssertTrue(linked.warnings.isEmpty)
        XCTAssertTrue(manager.fileExists(atPath: linked.url.path))
        XCTAssertFalse(manager.fileExists(atPath: normal.path))
        item.output.sendToTV = false
        let local = try await M4VEncoder.encode(XCTUnwrap(EncodingPlan(item)), in: normal) { _ in }
        XCTAssertEqual(local.url.deletingLastPathComponent().path, normal.path)
        XCTAssertTrue(manager.fileExists(atPath: local.url.path))
    }

    func testUnverifiedTVFileCannotTriggerCleanup() async throws {
        let folder = try temporaryFolder()
        let item = try await writableItem(in: folder)
        item.output.deleteSource = true
        item.output.sendToTV = true
        let invalid = folder.appendingPathComponent("corrupt.m4v")
        try Data("invalid".utf8).write(to: invalid)
        for location in [nil, invalid] {
            let actions = ExportActions(addToTV: { _ in TVLibrary.Track { location } },
                                        moveToTrash: { _ in XCTFail("Unsafe cleanup") }, tvPollAttempts: 1)
            let result = try await M4VEncoder.encode(XCTUnwrap(EncodingPlan(item)), in: folder, actions: actions) { _ in }
            XCTAssertTrue(result.addedToTV)
            XCTAssertFalse(result.warnings.isEmpty)
            XCTAssertFalse(result.sourceTrashed)
            XCTAssertTrue(FileManager.default.fileExists(atPath: result.url.path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(item.sourceURL).path))
        }
    }

    func testTVWaitsForReferenceOrCompleteCopyWithoutReimporting() async throws {
        for reference in [true, false] {
            let folder = try temporaryFolder()
            let item = try await writableItem(in: folder)
            item.output.sendToTV = true
            item.output.deleteSource = true
            item.metadata.name = "LaRoy, Texas"
            let copy = folder.appendingPathComponent("TV copy.m4v")
            var adds = 0, polls = 0, trash = 0
            var staged: URL?
            let actions = ExportActions(addToTV: { url in
                adds += 1
                staged = url
                return TVLibrary.Track {
                    polls += 1
                    if polls == 1 { throw ExportFailure("Track is not ready yet") }
                    if polls == 2 { return nil }
                    if reference { return url }
                    if polls == 4 { try Data([1]).write(to: copy) }
                    if polls == 5 { try Data(contentsOf: url).write(to: copy) }
                    return copy
                }
            }, moveToTrash: { _ in trash += 1 }, tvPollInterval: .milliseconds(1))
            let result = try await M4VEncoder.encode(XCTUnwrap(EncodingPlan(item)), in: folder, actions: actions) { _ in }
            let stage = try XCTUnwrap(staged)
            XCTAssertEqual(adds, 1)
            XCTAssertEqual(polls, reference ? 3 : 5)
            XCTAssertEqual(trash, 1)
            XCTAssertTrue(result.addedToTV && result.sourceTrashed)
            XCTAssertTrue(result.warnings.isEmpty, result.warnings.joined())
            XCTAssertEqual(result.url, reference ? stage : copy)
            XCTAssertEqual(FileManager.default.fileExists(atPath: stage.path), reference)
            XCTAssertTrue(FileManager.default.fileExists(atPath: result.url.path))
        }
    }

    func testStalledFastStartCopiesNeverReplaceTheCompleteExport() async throws {
        for preallocate in [false, true] {
            let folder = try temporaryFolder()
            let item = try await writableItem(in: folder)
            item.fastStart = true
            item.output.sendToTV = true
            item.output.deleteSource = true
            let copy = folder.appendingPathComponent("Incomplete.m4v")
            var complete = Data()
            var polls = 0
            let actions = ExportActions(addToTV: { url in
                complete = try Data(contentsOf: url)
                let media = try XCTUnwrap(complete.range(of: Data("mdat".utf8)))
                let index = try XCTUnwrap(complete.range(of: Data("moov".utf8)))
                XCTAssertLessThan(index.lowerBound, media.lowerBound)
                let cut = media.upperBound + (complete.count - media.upperBound) / 4
                var partial = complete.prefix(cut)
                if preallocate { partial.append(Data(repeating: 0, count: complete.count - cut)) }
                try partial.write(to: copy)
                return TVLibrary.Track { polls += 1; return copy }
            }, moveToTrash: { _ in XCTFail("A stalled copy cannot authorize deletion") },
               tvPollAttempts: 3, tvPollInterval: .milliseconds(1))
            let result = try await M4VEncoder.encode(XCTUnwrap(EncodingPlan(item)), in: folder, actions: actions) { _ in }
            XCTAssertEqual(polls, 3)
            XCTAssertTrue(result.addedToTV)
            XCTAssertFalse(result.sourceTrashed)
            XCTAssertTrue(result.warnings.joined().contains("incomplete"))
            XCTAssertEqual(try Data(contentsOf: result.url), complete)
            XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(item.sourceURL).path))
        }
    }

    func testTVLookupCancellationOrStagingReplacementPreservesOriginal() async throws {
        for cancel in [true, false] {
            let folder = try temporaryFolder()
            let item = try await writableItem(in: folder)
            item.output.sendToTV = true
            item.output.deleteSource = true
            let original = try XCTUnwrap(item.sourceURL)
            let plan = try XCTUnwrap(EncodingPlan(item))
            let actions = ExportActions(addToTV: { url in
                let copy = folder.appendingPathComponent("TV.m4v")
                try FileManager.default.copyItem(at: url, to: copy)
                return TVLibrary.Track {
                    if cancel {
                        withUnsafeCurrentTask { $0?.cancel() }
                    } else {
                        try Data("replacement".utf8).write(to: url, options: .atomic)
                    }
                    return copy
                }
            }, moveToTrash: { _ in XCTFail("Must preserve the source") }, tvPollInterval: .milliseconds(1))
            let task = Task { try await M4VEncoder.encode(plan, in: folder, actions: actions) { _ in } }
            let result = try await task.value
            XCTAssertTrue(result.addedToTV)
            XCTAssertFalse(result.sourceTrashed)
            XCTAssertFalse(result.warnings.isEmpty)
            XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: result.url.path))
            if !cancel { XCTAssertEqual(try Data(contentsOf: result.url), Data("replacement".utf8)) }
        }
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

    func testSandboxRefusalIsNotReportedAsAutomationPermission() async throws {
        let url = URL(fileURLWithPath: "/tmp/clip.m4v")
        let object = try XCTUnwrap(NSAppleEventDescriptor(descriptorType: DescType(typeObjectSpecifier),
                                                        data: NSAppleEventDescriptor.record().data))
        let track = try await TVLibrary.importFile(url) { event, _ in
            let reply = TVLibrary.addEvent(for: url)
            if event.eventID == 0x41646420 {
                reply.setParam(object, forKeyword: AEKeyword(keyDirectObject))
            } else {
                reply.setParam(NSAppleEventDescriptor(int32: -10004), forKeyword: AEKeyword(keyErrorNumber))
            }
            return reply
        }
        do {
            _ = try await track.location()
            XCTFail("A refused read must be reported")
        } catch {
            XCTAssertTrue(error is TVLibrary.SandboxDenied)
            XCTAssertFalse(error.localizedDescription.contains("Automation"))
        }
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
        let query = try TVLibrary.locationEvent(for: TVLibrary.confirm(reply))
        XCTAssertEqual(query.eventClass, 0x636f7265)
        XCTAssertEqual(query.eventID, 0x67657464)
        let property = try XCTUnwrap(query.paramDescriptor(forKeyword: AEKeyword(keyDirectObject)))
        XCTAssertEqual(property.descriptorType, typeObjectSpecifier)
        XCTAssertEqual(property.forKeyword(AEKeyword(keyAEKeyData))?.typeCodeValue, 0x704c6f63)
    }

    func testTVLocationQueriesUseOnlyTheReturnedTrack() async throws {
        let url = try temporaryFolder().appendingPathComponent("LaRoy, Texas (1080p HD).m4v")
        try Data([1]).write(to: url)
        let record = NSAppleEventDescriptor.record()
        record.setDescriptor(NSAppleEventDescriptor(typeCode: 0x6354726b), forKeyword: AEKeyword(keyAEDesiredClass))
        record.setDescriptor(NSAppleEventDescriptor(enumCode: OSType(formUniqueID)), forKeyword: AEKeyword(keyAEKeyForm))
        record.setDescriptor(NSAppleEventDescriptor(int32: 742), forKeyword: AEKeyword(keyAEKeyData))
        record.setDescriptor(.null(), forKeyword: AEKeyword(keyAEContainer))
        let object = try XCTUnwrap(record.coerce(toDescriptorType: DescType(typeObjectSpecifier)))
        for answer in ["direct", "file track", "properties", "denied"] {
            var adds = 0, reads = 0
            let track = try await TVLibrary.importFile(url) { event, _ in
                let reply = TVLibrary.addEvent(for: url)
                if event.eventID == 0x41646420 {
                    adds += 1
                    reply.setParam(object, forKeyword: AEKeyword(keyDirectObject))
                    return reply
                }
                reads += 1
                XCTAssertEqual(event.eventID, AEEventID(kAEGetData))
                let query = try XCTUnwrap(event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject)))
                let container = try XCTUnwrap(query.forKeyword(AEKeyword(keyAEContainer)))
                XCTAssertEqual(container.forKeyword(AEKeyword(keyAEKeyData))?.int32Value, 742)
                let property = query.forKeyword(AEKeyword(keyAEKeyData))?.typeCodeValue
                let file = NSAppleEventDescriptor(fileURL: url)
                if answer == "properties" && property == OSType(pProperties) {
                    let properties = NSAppleEventDescriptor.record()
                    properties.setDescriptor(file, forKeyword: 0x704c6f63)
                    reply.setParam(properties, forKeyword: AEKeyword(keyDirectObject))
                } else if answer == "direct" || (answer == "file track" &&
                             container.forKeyword(AEKeyword(keyAEDesiredClass))?.typeCodeValue == 0x63466c54) {
                    XCTAssertEqual(property, 0x704c6f63)
                    let list = NSAppleEventDescriptor.list()
                    list.insert(file, at: 1)
                    reply.setParam(list, forKeyword: AEKeyword(keyDirectObject))
                } else {
                    let code: Int32 = answer == "denied" ? -1743 : -1728
                    reply.setParam(NSAppleEventDescriptor(int32: code), forKeyword: AEKeyword(keyErrorNumber))
                }
                return reply
            }
            if answer == "denied" {
                do {
                    _ = try await track.location()
                    XCTFail("Permission errors must be reported")
                } catch {
                    XCTAssertTrue(error.localizedDescription.contains("Automation"))
                }
                XCTAssertEqual(reads, 1)
            } else {
                let location = try await track.location()
                XCTAssertEqual(location?.path, url.path)
            }
            XCTAssertEqual(adds, 1)
        }
    }

    func testTVLocationHandlesAliasesAndEscapedFilePaths() throws {
        let url = try temporaryFolder().appendingPathComponent("پله آخر #1, 50% (1080p HD).m4v")
        try Data([1]).write(to: url)
        let file = NSAppleEventDescriptor(fileURL: url)
        let alias = try XCTUnwrap(file.coerce(toDescriptorType: DescType(typeAlias)))
        for value in [file, alias, NSAppleEventDescriptor(string: url.path),
                      NSAppleEventDescriptor(string: url.absoluteString)] {
            let location = try XCTUnwrap(TVLibrary.fileURL(from: value))
            XCTAssertEqual(FileStamp(location), FileStamp(url))
        }
        for path in ["https://example.com/movie", "file://elsewhere/tmp/movie", "movie.m4v", ""] {
            XCTAssertNil(TVLibrary.fileURL(from: NSAppleEventDescriptor(string: path)))
        }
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
            let copy: Set<VideoPreset> = [.apple, .metadata, .metadataRename, .avc, .hd, .fullHD, .uhd]
            let encoder = copy.contains(preset) ? "copy" : (codec == "HEVC" ? "libx265" : "libx264")
            XCTAssertEqual(args[try XCTUnwrap(args.firstIndex(of: "-c:v:0")) + 1], encoder, preset.rawValue)
            XCTAssertEqual(args.contains("-filter:v:0"), !copy.contains(preset))
            XCTAssertThrowsError(try plan.arguments(tags: tags, cover: nil, target: tags))
        }
    }

    func testCopyDecisionsArePerStreamAndRespectOverrides() throws {
        var options = OutputOptions()
        let video = VideoStream(codec: "H.264", width: 1920, height: 800, avcConfiguration: "High@4.1")
        XCTAssertTrue(options.copiesVideo(video))
        XCTAssertTrue(options.copiesVideo(VideoStream(codec: "HEVC")))
        XCTAssertFalse(options.copiesVideo(VideoStream(codec: "VP9")))
        XCTAssertFalse(options.copiesVideo(VideoStream(codec: "H.264", avcConfiguration: "High 10@5")))
        XCTAssertTrue(options.copiesAudio(Track(kind: .stereo, input: "AAC, 2 ch")))
        XCTAssertTrue(options.copiesAudio(Track(kind: .surround, input: "Dolby Digital Plus, 6 ch")))
        XCTAssertFalse(options.copiesAudio(Track(kind: .surround, input: "DTS, 6 ch")))
        options.h264Level = "4.1"
        XCTAssertTrue(options.copiesVideo(video))
        options.h264Profile = "Main"
        XCTAssertFalse(options.copiesVideo(video))
        options.preset = .hd
        XCTAssertFalse(options.copiesVideo(video))
        options.preset = .fullHD
        XCTAssertTrue(options.copiesVideo(video))
        options.preset = .fullHDHQ
        XCTAssertFalse(options.copiesVideo(video))
    }

    private func streamHash(_ source: URL, map: String, in folder: URL) async throws -> Data {
        let file = folder.appendingPathComponent(UUID().uuidString)
        let args = ["-nostdin", "-loglevel", "error", "-protocol_whitelist", "fd", "-i", "fd:",
                    "-map", map, "-c", "copy", "-f", "hash", "-hash", "sha256", file.path]
        try await EncoderProcess().run(tool: XCTUnwrap(M4VEncoder.tool), source: source, arguments: args,
                                       durationMS: nil, scratch: folder, progress: { _ in })
        let bytes = try Data(contentsOf: file)
        XCTAssertTrue(bytes.starts(with: "SHA256=".utf8))
        return bytes
    }

    func testDefaultRemuxPreservesVideoAndAudioPacketsAndWritesAppleCredits() async throws {
        for ext in ["mkv", "mp4"] {
            let folder = try temporaryFolder()
            let item = try await localItem(ext)
            item.fastStart = ext == "mkv"
            for index in item.tracks.indices { item.tracks[index].enabled = true }
            item.metadata.people = [.actors: ["الف & ب", "Actor", "Actor"], .directors: ["Director"],
                                    .coDirectors: ["Co-director"], .writers: ["Writer"], .producers: ["Producer"]]
            item.metadata.sorting["Studio"] = "Example Studio"
            let tool = ext == "mkv" ? AppleMovieTags.encoder : "ابزار من"
            if ext == "mp4" { item.metadata.advanced["Encoding Tool"] = tool }
            let job = try XCTUnwrap(EncodingPlan(item))
            let result = try await M4VEncoder.encode(job, in: folder) { _ in }
            // The surround track becomes Dolby Digital with a stereo mix, so only stereo audio is copied.
            for map in ["0:V:0", "0:a:0"] {
                let before = try await streamHash(job.source, map: map, in: folder)
                let after = try await streamHash(result.url, map: map, in: folder)
                XCTAssertEqual(before, after, "\(ext) \(map)")
            }
            let data = try Data(contentsOf: result.url)
            let version = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
            XCTAssertEqual(AppleMovieTags.encoder, "miFlicks " + version)
            let encoded = try XCTUnwrap(data.range(of: Data([0xa9, 0x74, 0x6f, 0x6f])))
            let start = encoded.upperBound + 16
            XCTAssertEqual(data[start..<(start + tool.utf8.count)], Data(tool.utf8))
            XCTAssertNil(data.range(of: Data([0xa9, 0x65, 0x6e, 0x63])))
            XCTAssertNil(data.range(of: Data("miFlicks-reserved-".utf8)))
            XCTAssertNotNil(data.range(of: Data("com.apple.iTunes".utf8)))
            XCTAssertNotNil(data.range(of: Data("iTunMOVI".utf8)))
            let xmlStart = try XCTUnwrap(data.range(of: Data("<?xml".utf8))).lowerBound
            let xmlEnd = try XCTUnwrap(data.range(of: Data("</plist>".utf8))).upperBound
            let plist = try PropertyListSerialization.propertyList(from: data[xmlStart..<xmlEnd], format: nil)
            let movie = try XCTUnwrap(plist as? [String: Any])
            XCTAssertEqual(movie["studio"] as? String, "Example Studio")
            XCTAssertEqual(movie["cast"] as? [[String: String]], [["name": "الف & ب"], ["name": "Actor"]])
            XCTAssertEqual(movie["directors"] as? [[String: String]], [["name": "Director"], ["name": "Co-director"]])
            XCTAssertEqual(movie["screenwriters"] as? [[String: String]], [["name": "Writer"]])
            XCTAssertEqual(movie["producers"] as? [[String: String]], [["name": "Producer"]])
            let reimport = await FileInspection.read(result.url)
            XCTAssertEqual(reimport.embeddedMetadata?.people[.actors], ["الف & ب", "Actor"])
            XCTAssertEqual(reimport.embeddedMetadata?.people[.directors], ["Director", "Co-director"])
        }
    }

    func testTrackReferencesReachTheFile() async throws {
        for fastStart in [false, true] {
            let folder = try temporaryFolder()
            let item = try await localItem()
            item.fastStart = fastStart
            for index in item.tracks.indices { item.tracks[index].enabled = true }
            let subtitle = item.tracks[3]
            var forced = subtitle.duplicate()
            forced.forced = "Yes"
            item.tracks.append(forced)
            item.tracks[1].subtitleTrack = subtitle.id
            item.tracks[2].subtitleTrack = subtitle.id
            item.tracks[3].linkedTrack = forced.id
            let plan = try XCTUnwrap(EncodingPlan(item))
            XCTAssertEqual(plan.trackLinks.map(\.kind), [.subtitle, .fallback, .subtitle, .forced])
            let result = try await M4VEncoder.encode(plan, in: folder) { _ in }
            XCTAssertTrue(result.warnings.isEmpty)
            let asset = AVURLAsset(url: result.url)
            let audio = try await asset.loadTracks(withMediaType: .audio)
            let texts = try await asset.loadTracks(withMediaType: .subtitle)
            XCTAssertEqual(audio.count, 3)
            XCTAssertEqual(texts.count, 2)
            let fallback = try await audio[2].loadAssociatedTracks(ofType: .audioFallback)
            XCTAssertEqual(fallback.map(\.trackID), [audio[1].trackID])
            for index in [1, 2] {
                let follower = try await audio[index].loadAssociatedTracks(ofType: .selectionFollower)
                XCTAssertEqual(follower.map(\.trackID), [texts[0].trackID])
            }
            let only = try await texts[0].loadAssociatedTracks(ofType: .forcedSubtitlesOnly)
            XCTAssertEqual(only.map(\.trackID), [texts[1].trackID])
            // Chapters, credits and every sample offset must survive the rewritten header.
            let file = await FileInspection.read(result.url)
            XCTAssertEqual(file.chapters.map(\.title), ["Arrival", "پایان"])
            let before = try await streamHash(plan.source, map: "0:V:0", in: folder)
            let after = try await streamHash(result.url, map: "0:V:0", in: folder)
            XCTAssertEqual(before, after)
            // A disabled target leaves no dangling reference.
            item.tracks[1].enabled = false
            item.tracks[3].enabled = false
            XCTAssertTrue(try XCTUnwrap(EncodingPlan(item)).trackLinks.isEmpty)
        }
    }

    func testEpisodeTagsReachTheFile() async throws {
        let folder = try temporaryFolder()
        let item = try await localItem()
        item.metadata.changeKind(to: "TV Show")
        XCTAssertEqual(item.metadata.name, "")
        XCTAssertNotNil(item.metadata.show.nonempty)
        item.metadata.show = "How I Met Your Mother"
        item.metadata.season = "1"
        item.metadata.episode = "2"
        item.metadata.seasonSynopsis = "پدری برای فرزندانش تعریف می‌کند"
        XCTAssertTrue(try XCTUnwrap(EncodingPlan(item)).metadataDocument().contains("title=Episode 2\n"))
        item.metadata.name = "Purple Giraffe"
        let result = try await M4VEncoder.encode(XCTUnwrap(EncodingPlan(item)), in: folder) { _ in }
        let file = await FileInspection.read(result.url)
        XCTAssertEqual(file.tags["show"], "How I Met Your Mother")
        XCTAssertEqual(file.tags["title"], "Purple Giraffe")
        XCTAssertEqual(file.tags["seasonDescription"], item.metadata.seasonSynopsis)
        // The app's own export keeps its episode title when it is added again.
        let again = QueueItem(.placeholder(for: "Show.S01E02.m4v"))
        again.install(file)
        XCTAssertEqual(again.metadata.name, "Purple Giraffe")
        item.metadata.name = ""
        item.metadata.changeKind(to: "Movie")
        XCTAssertEqual(item.metadata.name, "How I Met Your Mother")
        XCTAssertEqual(item.metadata.show, "")
    }

    func testSubtitleEncodingFixesOldPersianText() async throws {
        let folder = try temporaryFolder()
        let tool = try XCTUnwrap(M4VEncoder.tool)
        let text = "سلام دنيا"
        var legacy = Data("1\n00:00:00,000 --> 00:00:01,500\n".utf8)
        legacy.append(try XCTUnwrap(text.data(using: String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.windowsArabic.rawValue))))))
        let srt = folder.appendingPathComponent("old.srt")
        try (legacy + Data("\n\n".utf8)).write(to: srt)
        let origin = try await localItem()
        let fixture = try XCTUnwrap(origin.sourceURL)
        let source = folder.appendingPathComponent("Old.mkv")
        try await EncoderProcess().run(tool: tool, source: fixture, arguments: [
            "-nostdin", "-loglevel", "error", "-i", fixture.path, "-i", srt.path, "-map", "0:V:0", "-map", "0:a:0",
            "-map", "1:s:0", "-c", "copy", source.path
        ], durationMS: nil, scratch: folder, progress: { _ in })
        let item = QueueItem(.placeholder(for: "Old.mkv"))
        item.sourceURL = source
        item.install(await FileInspection.read(source))
        let index = try XCTUnwrap(item.tracks.firstIndex { $0.kind == .subtitle })
        XCTAssertTrue(item.tracks[index].hasTextEncoding)
        item.tracks[index].encoding = "Arabic (Windows-1256)"
        let result = try await M4VEncoder.encode(XCTUnwrap(EncodingPlan(item)), in: folder) { _ in }
        XCTAssertNotNil(try Data(contentsOf: result.url).range(of: Data(text.utf8)))
    }

    func testSubtitlesThatStartTogetherAreBothKept() async throws {
        let folder = try temporaryFolder()
        let url = try XCTUnwrap(Bundle(for: EncodingTests.self).url(forResource: "Overlap", withExtension: "mkv"))
        let item = QueueItem(.placeholder(for: "Overlap.mkv"))
        item.sourceURL = url
        item.install(await FileInspection.read(url))
        let result = try await M4VEncoder.encode(XCTUnwrap(EncodingPlan(item)), in: folder) { _ in }
        let data = try Data(contentsOf: result.url)
        for text in ["Left", "Right", "Third", "Song", "Talk", "End"] {
            XCTAssertNotNil(data.range(of: Data(text.utf8)), text)
        }
        let texts = try await AVURLAsset(url: result.url).loadTracks(withMediaType: .subtitle)
        XCTAssertEqual(texts.count, 1)
    }

    func testProfileMenusShowTheResult() {
        var output = OutputOptions()
        let video = VideoStream(codec: "H.264", width: 1920, height: 800, avcConfiguration: "High@4.1")
        XCTAssertTrue(output.copiesVideo(video))
        XCTAssertEqual(output.avc(for: video).profile, "High")
        XCTAssertEqual(output.avc(for: video).level, "4.1")
        output.selectAVC(profile: "Main", level: "4.1", for: video)
        XCTAssertFalse(output.copiesVideo(video))
        XCTAssertEqual(output.avc(for: video).profile, "Main")
        XCTAssertEqual(output.avc(for: video).level, "4.1")
        output.selectAVC(profile: "High", level: "4.1", for: video)
        XCTAssertTrue(output.copiesVideo(video), "Choosing the source values again copies the video")
        XCTAssertEqual(output.avc(for: VideoStream(codec: "H.264", width: 1920, height: 800, avcConfiguration: "Main@4")).level, "4.0")
        for value in ["3.1", "4.0", "4.2", "5.1"] { XCTAssertTrue(OutputOptions.levels.contains(value)) }
    }

    func testHeaderProbeRecoversCompatibleStreamsWhenInspectionFails() async throws {
        let folder = try temporaryFolder()
        let item = try await localItem()
        item.install(FileInspection(warning: "Unknown container"))
        let plan = try XCTUnwrap(EncodingPlan(item))
        let result = try await M4VEncoder.encode(plan, in: folder) { _ in }
        XCTAssertFalse(result.warnings.isEmpty)
        for map in ["0:V:0", "0:a:0", "0:a:1"] {
            let before = try await streamHash(plan.source, map: map, in: folder)
            let after = try await streamHash(result.url, map: map, in: folder)
            XCTAssertEqual(before, after)
        }
    }

    func testColorReport() {
        func color(_ stream: String, _ extra: String = "") -> VideoColor {
            VideoColor(report: "Input #0, matroska\n  Stream #0:0: Video: mjpeg, yuvj420p (attached pic)\n  Stream #0:1: Video: \(stream)\n\(extra)")
        }
        let hdr = color("hevc (Main 10), yuv420p10le(tv, bt2020nc/bt2020/smpte2084, progressive), 3840x2160")
        XCTAssertEqual(hdr.transfer, "smpte2084")
        XCTAssertTrue(hdr.deep)
        XCTAssertFalse(hdr.dolbyVisionOnly)
        XCTAssertEqual(color("hevc, yuv420p10le(tv, bt2020nc/bt2020/arib-std-b67)").transfer, "arib-std-b67")
        let sdr = color("h264 (High), yuv420p(tv, bt709, progressive), 1920x1080")
        XCTAssertEqual(sdr, VideoColor())
        XCTAssertTrue(color("hevc, yuv420p10le(tv)", "      DOVI configuration record: version: 1.0, profile: 5, level: 6, compatibility id: 0").dolbyVisionOnly)
        XCTAssertFalse(color("hevc, yuv420p10le(tv)", "      DOVI configuration record: version: 1.0, profile: 8, level: 6, compatibility id: 1").dolbyVisionOnly)
    }

    func testConversionKeepsHDRInHEVCAndMapsItForH264() async throws {
        let folder = try temporaryFolder()
        let tool = try XCTUnwrap(M4VEncoder.tool)
        let sample = try await localItem()
        let fixture = try XCTUnwrap(sample.sourceURL)
        for transfer in ["smpte2084", "arib-std-b67"] {
            let url = folder.appendingPathComponent("HDR \(transfer).mkv")
            let x265 = "log-level=error:colorprim=bt2020:transfer=\(transfer):colormatrix=bt2020nc:hdr10=1"
                + ":master-display=G(13250,34500)B(7500,3000)R(34000,16000)WP(15635,16450)L(10000000,50):max-cll=1000,400"
            try await EncoderProcess().run(tool: tool, source: fixture, arguments: [
                "-nostdin", "-loglevel", "error", "-f", "lavfi", "-i", "testsrc2=s=640x360:r=24:d=1",
                "-c:v", "libx265", "-preset", "ultrafast", "-pix_fmt", "yuv420p10le", "-x265-params", x265, url.path
            ], durationMS: nil, scratch: folder, progress: { _ in })
            let source = await M4VEncoder.color(of: url, tool: tool, scratch: folder)
            XCTAssertEqual(source.transfer, transfer)
            XCTAssertTrue(source.deep)

            let item = QueueItem(.placeholder(for: url.lastPathComponent))
            item.sourceURL = url
            item.install(await FileInspection.read(url))
            // HQ presets always convert, even when the source codec already matches.
            item.output.preset = .fullHDHQHEVC
            let hevc = try await M4VEncoder.encode(XCTUnwrap(EncodingPlan(item)), in: folder) { _ in }
            XCTAssertTrue(hevc.warnings.isEmpty, hevc.warnings.joined())
            let kept = await M4VEncoder.color(of: hevc.url, tool: tool, scratch: folder)
            XCTAssertEqual(kept, source)
            item.output.preset = .fullHD
            let avc = try await M4VEncoder.encode(XCTUnwrap(EncodingPlan(item)), in: folder) { _ in }
            XCTAssertTrue(avc.warnings.first?.contains("SDR") == true)
            let mapped = await M4VEncoder.color(of: avc.url, tool: tool, scratch: folder)
            XCTAssertEqual(mapped, VideoColor())
            let header = try Data(contentsOf: avc.url)
            XCTAssertNil(header.range(of: Data("mdcv".utf8)), "SDR must not carry HDR mastering data")
            if transfer == "smpte2084" {
                let bytes = try Data(contentsOf: hevc.url)
                XCTAssertNotNil(bytes.range(of: Data("mdcv".utf8)), "HDR10 mastering data was lost")
            }
        }
    }

    func testHEVCIsCopiedWhenRewrapped() async throws {
        let folder = try temporaryFolder()
        let item = try await localItem()
        item.output.preset = .hevc
        let hevc = try await M4VEncoder.encode(XCTUnwrap(EncodingPlan(item)), in: folder) { _ in }
        let source = QueueItem(.placeholder(for: hevc.url.lastPathComponent))
        source.sourceURL = hevc.url
        source.install(await FileInspection.read(hevc.url))
        XCTAssertEqual(source.original.video?.codec, "HEVC")
        let copy = try await M4VEncoder.encode(XCTUnwrap(EncodingPlan(source)), in: folder) { _ in }
        let before = try await streamHash(hevc.url, map: "0:V:0", in: folder)
        let after = try await streamHash(copy.url, map: "0:V:0", in: folder)
        XCTAssertEqual(before, after)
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
        queue.startEncoding(in: folder) { job, directory, progress in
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
                let sound = file.tracks.filter { $0.kind != .subtitle }
                XCTAssertEqual(Set(sound.map(\.language)), ["Persian"])
                if [.metadata, .metadataRename].contains(preset) {
                    XCTAssertEqual(sound.map(\.codec), ["AAC", "AAC"], "The 5.1 source is copied and offers a new mix")
                } else if [.universal, .iPod, .iPhone].contains(preset) {
                    XCTAssertEqual(sound.map(\.codec), ["AAC"], preset.rawValue)
                    XCTAssertEqual(sound.map(\.channels), [2], preset.rawValue)
                } else {
                    XCTAssertEqual(sound.map(\.codec), ["AAC", "Dolby Digital"], preset.rawValue)
                    XCTAssertEqual(sound.map(\.channels), [2, 6], preset.rawValue)
                }
                XCTAssertEqual(file.tracks.filter { $0.kind == .subtitle }.map(\.language), ["Persian"])
                XCTAssertEqual(try Data(contentsOf: plan.source), before)
                let expected = preset == .metadata ? "Dune.2021.720p"
                    : preset.heightLimit == 480 ? "A new title (480p SD)" : "A new title (720p HD)"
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
