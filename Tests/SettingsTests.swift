import SwiftUI
import XCTest
@testable import miFlicks

final class SettingsTests: XCTestCase {
    private func temporaryFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func fixture(_ ext: String = "mkv") throws -> URL {
        try XCTUnwrap(Bundle(for: SettingsTests.self).url(forResource: "Dune.2021.720p", withExtension: ext))
    }

    private func offlineWorkspace(_ settings: AppSettings) -> Workspace {
        let catalog = Catalog(credentials: .empty, http: CatalogHTTP { _ in throw URLError(.notConnectedToInternet) })
        return Workspace(connection: CatalogConnection(catalog: catalog), settings: settings)
    }

    func testSettingsPersistAndBecomeDefaults() throws {
        let suite = "miFlicksTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.defaultOutput, OutputOptions())
        let preset = CustomPreset(name: "Mine", heightLimit: 720, codec: .hevc, quality: 1, passthrough: false)
        settings.values.presets = [preset]
        settings.values.preset = PresetChoice.custom(preset).id
        settings.values.deleteSource = true
        settings.values.folder = try FolderBookmark(temporaryFolder())
        settings.history["a"] = ["one"]

        let restored = AppSettings(defaults: defaults)
        XCTAssertEqual(restored.values, settings.values)
        XCTAssertEqual(restored.history["a"], ["one"])
        XCTAssertEqual(restored.defaultOutput.custom, preset)
        XCTAssertTrue(restored.defaultOutput.deleteSource)
        XCTAssertNotNil(restored.values.folder?.resolve())
        restored.removePreset(preset.id)
        XCTAssertEqual(restored.defaultOutput.choice, .builtIn(.apple))
        restored.resetFolders()
        XCTAssertNil(restored.values.folder)

        // One unreadable field must not discard the others.
        defaults.set(Data(#"{"preset":"1080p","optimize":true,"rules":[{"event":"Unknown"}]}"#.utf8), forKey: "appSettings")
        let partial = AppSettings(defaults: defaults)
        XCTAssertEqual(partial.defaultOutput.preset, .fullHD)
        XCTAssertTrue(partial.values.optimize)
        XCTAssertEqual(partial.values.rules.count, 8)
        let old = Data(#"{"language":"Persian","preferTVDB":true,"automatic":false,"useApple":false}"#.utf8)
        let preferences = try JSONDecoder().decode(CatalogPreferences.self, from: old)
        XCTAssertEqual(preferences.language, .persian)
        XCTAssertEqual(preferences.country, "US")
    }

    func testCustomPresetControlsTheEncoder() async throws {
        let folder = try temporaryFolder()
        let item = QueueItem(.placeholder(for: "Dune.2021.720p.mkv"))
        item.sourceURL = try fixture()
        item.install(await FileInspection.read(try fixture()))
        var preset = CustomPreset(name: "Small", heightLimit: 480, codec: .hevc, quality: 0, audioBitrate: 96)
        item.output.choice = .custom(preset)
        let result = try await M4VEncoder.encode(XCTUnwrap(EncodingPlan(item)), in: folder) { _ in }
        XCTAssertEqual(result.url.lastPathComponent, "Dune (480p SD).m4v")
        let file = await FileInspection.read(result.url)
        XCTAssertEqual(file.videoStream?.codec, "HEVC")
        XCTAssertEqual(file.videoStream?.height, 480)

        let video = VideoStream(codec: "HEVC", width: 640, height: 360)
        XCTAssertTrue(item.output.copiesVideo(video))
        preset.passthrough = false
        preset.surround = false
        item.output.choice = .custom(preset)
        XCTAssertFalse(item.output.copiesVideo(video))
        var surround = Track(kind: .surround, input: "Dolby Digital, 6 ch")
        surround.sourceIndex = 0
        XCTAssertFalse(item.output.copiesAudio(surround))
        item.tracks = [surround]
        let args = try XCTUnwrap(EncodingPlan(item)).arguments(tags: folder, cover: nil, target: folder.appendingPathComponent("a.m4v"))
        XCTAssertEqual(args[try XCTUnwrap(args.firstIndex(of: "-ac:a:0")) + 1], "2")
        XCTAssertEqual(args[try XCTUnwrap(args.firstIndex(of: "-b:a:0")) + 1], "96k")
        XCTAssertEqual(args[try XCTUnwrap(args.firstIndex(of: "-crf:v:0")) + 1], "32")
        item.output.choice = .builtIn(.fullHD)
        XCTAssertNil(item.output.custom)
        XCTAssertTrue(item.output.copiesAudio(surround))
    }

    func testMetadataPresetsNameTheFile() {
        let item = QueueItem(.film)
        item.output.preset = .metadata
        XCTAssertEqual(item.exportFilename, "F1.m4v")
        item.metadata.name = "Another Title"
        XCTAssertEqual(item.exportFilename, "F1.m4v")
        item.output.preset = .metadataRename
        XCTAssertEqual(item.exportFilename, "Another Title (2160p UHD).m4v")
        XCTAssertEqual(VideoPreset.listed.count, VideoPreset.allCases.count)
    }

    func testRulesReadConditionsAndTemplates() {
        let settings = AppSettings()
        let item = QueueItem(.episode)
        XCTAssertEqual(RuleEngine.expand("{show} - S{season}E{episode} - {name}", for: item), "The Night Shift - S01E02 - First Light")
        item.metadata.year = ""
        item.metadata.name = "A {year}"
        XCTAssertEqual(RuleEngine.expand("{name} ({year})", for: item), "A {year}")
        item.metadata.synopsis = "Long text"
        item.metadata.tagline = "Short"
        RuleEngine.run(.metadata, on: item, settings: settings)
        XCTAssertEqual(item.metadata.tagline, "Short", "Optional rules start inactive")
        for index in settings.values.rules.indices { settings.values.rules[index].active = true }
        RuleEngine.run(.metadata, on: item, settings: settings)
        XCTAssertEqual(item.metadata.tagline, "Long text")
        XCTAssertEqual(item.output.titleOverride, "The Night Shift - S01E02 - A {year}")

        func matches(_ field: Rule.Condition.Field, _ comparison: Rule.Condition.Comparison, _ value: String) -> Bool {
            Rule.Condition(field: field, comparison: comparison, value: value).matches(item)
        }
        XCTAssertTrue(matches(.filename, .begins, "the.night"))
        XCTAssertTrue(matches(.minutes, .above, "41"))
        XCTAssertFalse(matches(.minutes, .above, "42"))
        XCTAssertTrue(matches(.codec, .differs, "HEVC"))
        XCTAssertFalse(matches(.name, .contains, ""))
        var rule = Rule(event: .load, conditions: [Rule.Condition(field: .kind, comparison: .equals, value: "Movie"),
                                                   Rule.Condition(field: .show, comparison: .contains, value: "night")])
        XCTAssertFalse(rule.matches(item))
        rule.matchAll = false
        XCTAssertTrue(rule.matches(item))
        XCTAssertEqual(MediaTitle.threeDigitEpisode("Show.Name.102.720p.mkv")?.show, "Show Name")
        XCTAssertEqual(MediaTitle.threeDigitEpisode("Show.Name.102.720p.mkv")?.number.label, "S01E02")
        for name in ["Movie.720p.mkv", "Movie.2021.mkv", "300.mkv", "Show.S01E02.mkv"] {
            XCTAssertNil(MediaTitle.threeDigitEpisode(name), name)
        }
        for event in Rule.Event.allCases {
            let allowed = Rule.Action.Kind.available(for: event)
            for rule in Rule.builtIn where rule.event == event {
                XCTAssertTrue(rule.actions.allSatisfy { allowed.contains($0.kind) }, rule.name)
            }
        }
    }

    func testLoadRulesTagAndRedirectTheSearch() async throws {
        let settings = AppSettings()
        let item = QueueItem(.placeholder(for: "Show.Name.102.mkv"))
        item.install(await FileInspection.read(try fixture()))
        RuleEngine.load(item, settings: settings)
        XCTAssertEqual(item.metadata.definition, "HD 720p")
        XCTAssertNil(item.searchHint)
        XCTAssertTrue(item.prefersWideArtwork)
        let document = try XCTUnwrap({ item.sourceURL = try fixture(); return EncodingPlan(item) }()).metadataDocument()
        XCTAssertTrue(document.contains("hd_video=1\n"))

        for index in settings.values.rules.indices { settings.values.rules[index].active.toggle() }
        RuleEngine.load(item, settings: settings)
        XCTAssertEqual(item.metadata.definition, "")
        XCTAssertFalse(item.prefersWideArtwork)
        XCTAssertEqual(item.searchHint?.text, "Show Name")
        XCTAssertEqual(item.searchHint?.number?.label, "S01E02")
        let wide = try XCTUnwrap(URL(string: "https://image.tmdb.org/t/p/w780/w.jpg"))
        let tall = try XCTUnwrap(URL(string: "https://image.tmdb.org/t/p/w500/p.jpg"))
        var match = Metadata(name: "Match", catalogID: "x")
        match.setImages([wide], posters: [tall])
        match.artwork = .remote(wide)
        item.applyMatch(match)
        XCTAssertEqual(item.metadata.artwork, .remote(tall))
    }

    func testCountrySelectsTheContentRating() async throws {
        let http = CatalogHTTP { _ in
            (Data(#"{"id":7,"title":"Film","release_dates":{"results":[{"iso_3166_1":"US","release_dates":[{"certification":"R"}]},{"iso_3166_1":"DE","release_dates":[{"certification":""},{"certification":"16"}]}]}}"#.utf8), 200)
        }
        let hit = CatalogHit(source: .tmdb, kind: .movie, key: 7, title: "Film", year: "")
        for (country, rating) in [("US", "R"), ("DE", "16"), ("FR", "R")] {
            let catalog = Catalog(credentials: CatalogCredentials(tmdbToken: "t", tvdbKey: ""),
                                  preferences: CatalogPreferences(country: country), http: http)
            let info = try await catalog.resolve(hit, language: .english, number: nil, previous: Metadata(name: ""))
            XCTAssertEqual(info.contentRating, rating)
        }
    }

    @MainActor
    func testProcessingRulesMoveAndTagTheExport() throws {
        let folder = try temporaryFolder()
        let settings = AppSettings()
        settings.values.rules = [Rule(name: "File", event: .processed, actions: [
            Rule.Action(kind: .subfolder, value: "../{show}/Season {season}"), Rule.Action(kind: .finderTag, value: "Done")
        ])]
        let export = folder.appendingPathComponent("Episode.m4v")
        try Data("video".utf8).write(to: export)
        let item = QueueItem(.episode)
        let result = RuleEngine.finish(ExportResult(url: export), item: item, folder: folder, settings: settings)
        XCTAssertTrue(result.warnings.isEmpty, result.warnings.joined())
        XCTAssertEqual(result.url.path, folder.appendingPathComponent("The Night Shift/Season 01/Episode.m4v").path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.url.path))
        XCTAssertEqual(try result.url.resourceValues(forKeys: [.tagNamesKey]).tagNames, ["Done"])
        let kept = RuleEngine.finish(ExportResult(url: result.url, addedToTV: true), item: item, folder: folder, settings: settings)
        XCTAssertEqual(kept.url, result.url, "TV owns files in its library")
    }

    @MainActor
    func testWatchFolderImportsOnlyNewFinishedVideosOnce() async throws {
        let folder = try temporaryFolder()
        let settings = AppSettings()
        let entry = WatchFolder(folder: try FolderBookmark(folder), start: false)
        settings.values.watchFolders = [entry]
        let workspace = offlineWorkspace(settings)
        let watcher = FolderWatcher(workspace)
        workspace.watcher = watcher
        let manager = FileManager.default
        try manager.copyItem(at: fixture(), to: folder.appendingPathComponent("Old.mkv"))
        await watcher.scan()
        await watcher.scan()
        XCTAssertTrue(workspace.items.isEmpty, "Existing videos are not new")

        let new = folder.appendingPathComponent("New.mkv")
        try Data("partial".utf8).write(to: new)
        await watcher.scan()
        try manager.removeItem(at: new)
        try manager.copyItem(at: fixture(), to: new)
        await watcher.scan()
        XCTAssertTrue(workspace.items.isEmpty, "A growing file must wait")
        await watcher.scan()
        XCTAssertEqual(workspace.items.map(\.original.sourceName), ["New.mkv"])
        await watcher.scan()
        try manager.moveItem(at: new, to: folder.appendingPathComponent("Renamed.mkv"))
        let output = folder.appendingPathComponent("Export.m4v")
        try manager.copyItem(at: fixture("mp4"), to: output)
        watcher.ignore(output)
        await watcher.scan()
        await watcher.scan()
        XCTAssertEqual(workspace.items.count, 1, "Renamed files and exports are not imported again")
        XCTAssertTrue(workspace.automatic.isEmpty)

        // A relaunch keeps the history but still finds files that arrived in between.
        try manager.copyItem(at: fixture(), to: folder.appendingPathComponent("Later.mkv"))
        settings.values.watchFolders[0].start = true
        let next = offlineWorkspace(settings)
        let second = FolderWatcher(next)
        await second.scan()
        await second.scan()
        XCTAssertEqual(next.items.map(\.original.sourceName), ["Later.mkv"])
        XCTAssertEqual(next.automatic, Set(next.items.map(\.id)))
        next.automatic = []
        for item in next.items + workspace.items { await item.lookupTask?.value }
    }

    @MainActor
    func testAutomaticStartLeavesOtherVideosAlone() async throws {
        let workspace = Workspace()
        let folder = try temporaryFolder()
        let ids = workspace.insert([.placeholder(for: "manual.mkv"), .placeholder(for: "watched.mkv")])
        for item in workspace.items { item.sourceURL = folder.appendingPathComponent(item.original.sourceName) }
        workspace.items[1].output.folder = try FolderBookmark(folder)
        workspace.startEncoding(in: folder, only: [ids[1]]) { job, directory, _ in
            XCTAssertEqual(directory.resolvingSymlinksInPath().path, folder.resolvingSymlinksInPath().path)
            return ExportResult(url: directory.appendingPathComponent(job.source.lastPathComponent + ".m4v"))
        }
        await workspace.encodingTask?.value
        XCTAssertEqual(workspace.items[0].exportState, .pending)
        XCTAssertTrue(workspace.items[1].exportState.saved)
    }

    @MainActor
    func testSettingsTabsFitTheirWindow() {
        let workspace = Workspace()
        for tab in SettingsWindow.Tab.allCases {
            let view = NSHostingView(rootView: SettingsWindow(workspace: workspace, tab: tab))
            view.layoutSubtreeIfNeeded()
            XCTAssertEqual(view.fittingSize.width, 640, accuracy: 1, tab.rawValue)
            XCTAssertLessThan(view.fittingSize.height, 560, tab.rawValue)
        }
    }
}
