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
