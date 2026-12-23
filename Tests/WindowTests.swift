import AppKit
import SwiftUI
import XCTest
@testable import miFlicks

final class WindowTests: XCTestCase {
    @MainActor
    func testInspectorLayoutsAtReferenceSize() async throws {
        let model = Workspace()
        checkLayout(model, "Empty")
        let loading = model.insert([.film], loading: true)
        checkLayout(model, "Loading")
        model.finishLoading(loading)
        for tab in InspectorTab.allCases {
            model.show(tab)
            checkLayout(model, tab.rawValue)
        }
        model.currentID = try XCTUnwrap(model.selected).id
        model.position = 1
        model.batchCount = 2
        model.progress = 0.5
        checkLayout(model, "Encoding")
        model.stopping = true
        checkLayout(model, "Stopping")
        model.inspectorVisible = false
        checkLayout(model, "Queue only")
    }

    @MainActor
    func testProgressFitsTheActiveCover() throws {
        let model = Workspace()
        model.insert([.episode, .placeholder(for: "Second.mp4")])
        let size = NSSize(width: Layout.width - Layout.inspector, height: Layout.height)
        let view = NSHostingView(rootView: QueueView(workspace: model).background(Color.white)
            .preferredColorScheme(.light))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.contentView = view
        view.setFrameSize(size)
        for index in model.items.indices {
            model.currentID = model.items[index].id
            model.progress = 0.63
            model.position = index + 1
            model.batchCount = 2
            model.items[index].exportState = .encoding
            view.layoutSubtreeIfNeeded()
            XCTAssertLessThanOrEqual(view.fittingSize.width, size.width + 1)
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            let sample = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
            sample.name = "QueueProgress\(index)"
            sample.lifetime = .keepAlways
            add(sample)
        }
    }

    @MainActor
    func testSettingsInspectorAtSidebarWidth() throws {
        let item = QueueItem(.film)
        item.metadata.name = "American Sniper"
        item.output.preset = .fullHD
        item.output.sendToTV = true
        let size = NSSize(width: Layout.inspector, height: Layout.height - Layout.toolbar)
        let view = NSHostingView(rootView: InspectorContent(item: item, tab: .settings)
            .background(Color(red: 0.90, green: 0.94, blue: 0.93))
            .preferredColorScheme(.light))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.contentView = view
        view.setFrameSize(size)
        view.layoutSubtreeIfNeeded()
        XCTAssertLessThanOrEqual(view.fittingSize.width, size.width + 1)
        XCTAssertLessThanOrEqual(view.fittingSize.height, size.height + 1)
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let sample = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        sample.name = "SettingsInspector"
        sample.lifetime = .keepAlways
        add(sample)
        item.output.sendToTV = false
        item.metadata.name = String(repeating: "عنوان فیلم", count: 12)
        view.layoutSubtreeIfNeeded()
        XCTAssertLessThanOrEqual(view.fittingSize.width, size.width + 1)
    }

    @MainActor
    func testLookupContentSizesAndArtworkResources() async throws {
        let names = Set(Metadata.Artwork.samples.compactMap(\.imageName))
        XCTAssertEqual(names.count, 5)
        for name in names {
            let url = try XCTUnwrap(Bundle.main.url(forResource: name, withExtension: "jpg"), name)
            XCTAssertNotNil(NSImage(contentsOf: url), name)
        }

        let titles = NSHostingView(rootView: MetadataLookupPopover(query: "F1") { _ in })
        let gallery = NSHostingView(rootView: ArtworkPopover(selection: .constant(.racing)))
        XCTAssertEqual(titles.fittingSize, NSSize(width: 420, height: 280))
        XCTAssertEqual(gallery.fittingSize, NSSize(width: 420, height: 350))
    }

    @MainActor
    private func checkLayout(_ model: Workspace, _ name: String) {
        let view = NSHostingView(rootView: WorkspaceView(workspace: model).preferredColorScheme(.light))
        let size = NSSize(width: Layout.width, height: Layout.height)
        view.setFrameSize(size)
        view.layoutSubtreeIfNeeded()
        XCTAssertLessThanOrEqual(view.fittingSize.width, size.width + 1, name)
        XCTAssertLessThanOrEqual(view.fittingSize.height, size.height + 1, name)
    }
}
