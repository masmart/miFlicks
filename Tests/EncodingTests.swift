import AVFoundation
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
            return ExportResult(url: directory.appendingPathComponent(job.output.filename))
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
        for ext in ["mkv", "mp4"] {
            for (index, preset) in VideoPreset.allCases.enumerated() {
                let item = try await localItem(ext)
                item.output.preset = preset
                item.output.filename = "فیلم.mov"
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
                let suffix = expectedNames.isEmpty ? "" : " (\(expectedNames.count + 1))"
                expectedNames.insert("فیلم" + suffix + ".m4v")
            }
        }
        let results = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertEqual(Set(results), expectedNames)
    }
}
