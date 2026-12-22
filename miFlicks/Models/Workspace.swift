import Foundation
import Observation

@Observable
final class Workspace {
    let connection: CatalogConnection

    init(connection: CatalogConnection = CatalogConnection()) {
        self.connection = connection
    }

    private(set) var items: [QueueItem] = []
    private(set) var selection: UUID?
    private var pendingSelection: UUID?
    var inspector: InspectorTab = .metadata
    var inspectorVisible = true
    var progress: Double?

    var selected: QueueItem? { items.first { $0.id == selection } }
    // There is no save/export step in the preview. Even a finished preview is unsaved.
    var hasUnsavedVideos: Bool { !items.isEmpty }
    var isPreviewing: Bool { progress != nil }
    var canStart: Bool { !items.isEmpty && !items.contains { $0.loading || $0.identifying } }
    var canRemove: Bool { selection != nil && !isPreviewing }

    @discardableResult
    func insert(_ drafts: [VideoDraft], loading: Bool = false) -> [UUID] {
        guard !isPreviewing, !drafts.isEmpty else { return [] }
        let additions = drafts.map { QueueItem($0, loading: loading) }
        items.append(contentsOf: additions)
        if loading {
            pendingSelection = additions.first?.id
        } else {
            select(additions.first?.id)
        }
        return additions.map(\.id)
    }

    func finishLoading(_ ids: [UUID]) {
        let batch = Set(ids)
        for item in items where batch.contains(item.id) { item.loading = false }
        if let pendingSelection, batch.contains(pendingSelection) { select(pendingSelection) }
    }

    func select(_ id: UUID?) {
        if let id, !items.contains(where: { $0.id == id && !$0.loading }) { return }
        pendingSelection = nil
        selection = id
    }

    func removeSelection() {
        guard canRemove, let index = items.firstIndex(where: { $0.id == selection }) else { return }
        items[index].lookupTask?.cancel()
        items.remove(at: index)
        selection = items.dropFirst(index).first(where: { !$0.loading })?.id
            ?? items.last(where: { !$0.loading })?.id
    }

    func clear() {
        guard !isPreviewing else { return }
        for item in items { item.lookupTask?.cancel() }
        items.removeAll()
        select(nil)
    }

    func show(_ tab: InspectorTab) {
        inspector = tab
        inspectorVisible = true
    }

    func step(by delta: Int) {
        let ready = items.filter { !$0.loading }
        guard !ready.isEmpty else { return }
        let current = ready.firstIndex(where: { $0.id == selection }) ?? (delta > 0 ? -1 : ready.count)
        select(ready[min(ready.count - 1, max(0, current + delta))].id)
    }
}
