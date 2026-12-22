import AppKit
import SwiftUI
import XCTest
@testable import miFlicks

final class WindowTests: XCTestCase {
    @MainActor
    func testInspectorLayoutsAtReferenceSize() async throws {
        let artwork = try XCTUnwrap(Bundle.main.url(forResource: "F1", withExtension: "jpg"))
        XCTAssertNotNil(NSImage(contentsOf: artwork))
        let model = Workspace()
        checkLayout(model, "Empty")
        let loading = model.insert([.film], loading: true)
        checkLayout(model, "Loading")
        model.finishLoading(loading)
        for tab in InspectorTab.allCases {
            model.show(tab)
            checkLayout(model, tab.rawValue)
        }
        model.inspectorVisible = false
        checkLayout(model, "Queue only")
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
