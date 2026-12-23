import AppKit
import SwiftUI

struct MetadataLookupPopover: View {
    @Environment(\.dismiss) private var dismiss
    @State private var queryText: String
    @State private var kind: MediaKind
    @State private var language: CatalogLanguage
    @State private var hits: [CatalogHit] = []
    @State private var selection = 0
    @State private var loaded: CatalogQuery?
    @State private var submitted: CatalogHit?
    @State private var failure: String?
    @State private var retry = 0
    @State private var page = 1
    @State private var more = false
    @State private var loadingNext = false

    private let previous: Metadata
    private let duration: Double?
    private let catalog: Catalog
    private let apply: (Metadata) -> Void

    init(query: String, showsOnly: Bool = false, previous: Metadata = Metadata(name: ""),
         duration: Double? = nil, catalog: Catalog = Catalog(), apply: @escaping (Metadata) -> Void) {
        _queryText = State(initialValue: query)
        _kind = State(initialValue: showsOnly ? .series : .movie)
        _language = State(initialValue: catalog.preferences.language)
        self.previous = previous
        self.duration = duration
        self.catalog = catalog
        self.apply = apply
    }

    private var query: CatalogQuery {
        let hint = MediaTitle(queryText)
        let useHint = hint.number != nil || !hint.year.isEmpty
        return CatalogQuery(text: useHint ? hint.name : queryText, kind: kind, language: language,
                            year: hint.year, number: number)
    }

    private struct SearchID: Equatable {
        let query: CatalogQuery
        let attempt: Int
    }

    private var number: EpisodeNumber? {
        guard kind == .series else { return nil }
        let hint = MediaTitle(queryText).number
        if catalog.provider(for: kind) == .tvdb && previous.useDVDOrder {
            return hint ?? previous.episodeNumber
        }
        return hint ?? EpisodeNumber(season: previous.season, episode: previous.episode)
    }

    private var selected: CatalogHit? {
        guard loaded == query, failure == nil, submitted == nil, hits.indices.contains(selection) else { return nil }
        return hits[selection]
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                LookupSearchField(text: $queryText, move: { offset in
                    selection = max(0, min(selection + offset, hits.count - 1))
                }, submit: confirm, cancel: { dismiss() })
                .frame(maxWidth: .infinity)
                .accessibilityLabel(kind == .series ? "Search shows" : "Search movies")
                if catalog.provider(for: kind) == .apple {
                    Text("English · US").foregroundStyle(.secondary).frame(width: 110)
                } else {
                    Picker("Language", selection: $language) {
                        LanguageOptions()
                    }
                    .labelsHidden().pickerStyle(.menu).frame(width: 128)
                }
            }
            .frame(height: 24)
            .disabled(submitted != nil)

            results
                .frame(maxWidth: .infinity)
                .frame(height: 176)
                .background(.primary.opacity(0.035))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.12)).allowsHitTesting(false)
                }

            HStack(spacing: 8) {
                Picker("Search in", selection: $kind) {
                    ForEach(MediaKind.allCases, id: \.self) { scope in
                        Text(scope.rawValue).tag(scope)
                    }
                }
                .labelsHidden().pickerStyle(.segmented).frame(width: 146)
                .disabled(submitted != nil)
                if let number {
                    let prefix = previous.useDVDOrder && catalog.provider(for: kind) == .tvdb ? "DVD " : ""
                    Text(prefix + number.label).font(.caption).monospacedDigit()
                }
                Spacer(minLength: 0)
                if catalog.isDemo {
                    SettingsLink { Text("Demo · Connect…").font(.caption) }.buttonStyle(.link)
                } else if catalog.provider(for: kind) != .tmdb {
                    let source = catalog.provider(for: kind)
                    Link(source.rawValue, destination: source.website).font(.caption)
                }
                Button("OK", action: confirm)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(selected == nil)
            }
            .frame(height: 24)
        }
        .controlSize(.regular)
        .font(.system(size: 13))
        .padding(20)
        .frame(width: 420, height: 280)
        .onExitCommand { dismiss() }
        .task(id: SearchID(query: query, attempt: retry)) { await search(query) }
        .task(id: loadingNext) {
            if loadingNext { await appendPage(to: query) }
        }
        .task(id: submitted?.id) {
            if let hit = submitted { await resolve(hit) }
        }
    }

    @ViewBuilder private var results: some View {
        if submitted != nil || loaded != query {
            ProgressView(submitted == nil ? "Searching…" : "Loading details…").controlSize(.small)
        } else if let failure {
            VStack(spacing: 12) {
                Text(failure).foregroundStyle(.secondary).multilineTextAlignment(.center)
                HStack {
                    if hits.isEmpty {
                        Button("Retry") { retry += 1 }
                    } else {
                        Button("Back to Results") { self.failure = nil }
                    }
                    SettingsLink { Text("Settings…") }
                }
            }
            .padding(.horizontal, 16)
        } else if hits.isEmpty {
            Text(query.trimmed.isEmpty ? "Type a title to search" : "No matches")
                .foregroundStyle(.secondary)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(hits.enumerated()), id: \.element.id) { index, hit in
                            resultRow(hit, at: index).id(hit.id)
                        }
                        if more {
                            if loadingNext {
                                ProgressView().controlSize(.small).frame(height: 28)
                            } else {
                                Button("More Results") { loadingNext = true }
                                    .buttonStyle(.link).frame(height: 28)
                            }
                        }
                    }
                    .padding(10)
                }
                .onChange(of: selection) { _, index in
                    if hits.indices.contains(index) { proxy.scrollTo(hits[index].id) }
                }
            }
        }
    }

    private func resultRow(_ hit: CatalogHit, at index: Int) -> some View {
        let highlighted = selection == index
        let score = hit.matchScore(for: query, duration: duration)
        return Button { selection = index } label: {
            HStack(spacing: 10) {
                Text(hit.label).lineLimit(1)
                Spacer(minLength: 0)
                if let length = hit.runtimeLabel {
                    Text(length).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                        .accessibilityLabel("Running time \(length)")
                }
                ZStack(alignment: .leading) {
                    Capsule().fill(.primary.opacity(0.10)).frame(width: 44)
                    Capsule().fill(Color.blue).frame(width: 44 * CGFloat(score))
                }
                .frame(height: 5)
                .accessibilityHidden(true)
            }
            .frame(height: 26)
            .overlay(alignment: .bottom) {
                if index + 1 < hits.count && !highlighted && index + 1 != selection { Divider() }
            }
            .padding(.horizontal, 6)
            .background(.primary.opacity(highlighted ? 0.10 : 0), in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(hit.overview.nonempty ?? hit.label)
        .accessibilityValue("\(Int((score * 100).rounded())) percent match")
        .accessibilityAddTraits(highlighted ? .isSelected : [])
    }

    private func confirm() {
        guard let hit = selected else { return }
        loadingNext = false
        submitted = hit
    }

    @MainActor private func search(_ request: CatalogQuery) async {
        loaded = nil
        more = false
        loadingNext = false
        page = 1
        failure = nil
        selection = 0
        hits = []
        do {
            if !catalog.isDemo && !request.trimmed.isEmpty {
                try await Task.sleep(for: .milliseconds(catalog.provider(for: request.kind) == .apple ? 650 : 325))
            }
            let matches = try await catalog.searchPage(request, number: 1, duration: duration)
            try Task.checkCancellation()
            guard request == query else { return }
            hits = matches.hits
            more = matches.hasMore
        } catch {
            guard !Task.isCancelled, request == query else { return }
            failure = error.localizedDescription
        }
        loaded = request
    }

    @MainActor private func appendPage(to request: CatalogQuery) async {
        let next = page + 1
        do {
            let response = try await catalog.searchPage(request, number: next, duration: duration)
            try Task.checkCancellation()
            guard request == query, loaded == request else { return }
            let seen = Set(hits.map(\.id))
            let additions = response.hits.filter { !seen.contains($0.id) }
            // Merge the new page into the order without moving the highlight to another title.
            let current = hits.indices.contains(selection) ? hits[selection].id : nil
            hits = CatalogHit.ranked(hits + additions, for: request, duration: duration)
            selection = hits.firstIndex { $0.id == current } ?? 0
            page = next
            more = !additions.isEmpty && response.hasMore
        } catch {
            guard !Task.isCancelled, request == query else { return }
            failure = error.localizedDescription
        }
        loadingNext = false
    }

    @MainActor private func resolve(_ hit: CatalogHit) async {
        do {
            let appleSeasonOnly = hit.source == .apple && previous.episode.isEmpty
            if kind == .series && number == nil && !appleSeasonOnly &&
                (!previous.season.isEmpty || !previous.episode.isEmpty ||
                 (hit.source == .tvdb && previous.useDVDOrder && previous.hasDVDFields)) {
                throw CatalogError.invalidNumber
            }
            let metadata = try await catalog.resolve(hit, language: language, number: number, previous: previous)
            try Task.checkCancellation()
            guard hit.id == submitted?.id else { return }
            apply(metadata)
            dismiss()
        } catch {
            guard !Task.isCancelled else { return }
            failure = error.localizedDescription
            submitted = nil
        }
    }
}

// Keep the system search bezel, clear button, focus ring and text selection.
private struct LookupSearchField: NSViewRepresentable {
    @Binding var text: String
    let move: (Int) -> Void
    let submit: () -> Void
    let cancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSSearchField {
        let field = FocusedSearchField(frame: .zero)
        field.placeholderString = "Search"
        field.stringValue = text
        field.delegate = context.coordinator
        field.sendsSearchStringImmediately = true
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    // A popover can measure its contents before it has a window.
    private final class FocusedSearchField: NSSearchField {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window else { return }
                window.makeFirstResponder(self)
                self.selectText(nil)
            }
        }
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
    }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var parent: LookupSearchField
        init(_ parent: LookupSearchField) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSSearchField else { return }
            parent.text = field.stringValue
        }

        func searchFieldDidEndSearching(_ sender: NSSearchField) {
            if sender.stringValue.isEmpty && !parent.text.isEmpty { parent.text = "" }
        }

        func control(_ control: NSControl, textView: NSTextView,
                     doCommandBy commandSelector: Selector) -> Bool {
            guard !textView.hasMarkedText() else { return false }
            switch commandSelector {
            case #selector(NSResponder.moveUp(_:)): parent.move(-1)
            case #selector(NSResponder.moveDown(_:)): parent.move(1)
            case #selector(NSResponder.insertNewline(_:)): parent.submit()
            case #selector(NSResponder.cancelOperation(_:)): parent.cancel()
            default: return false
            }
            return true
        }
    }
}

struct ArtworkPopover: View {
    @Binding var selection: Metadata.Artwork
    var images: [Metadata.Artwork] = Metadata.Artwork.samples
    var appleTitle = false
    @Environment(\.dismiss) private var dismiss
    @State private var hovering: Metadata.Artwork?
    @State private var loading: Set<Metadata.Artwork> = [.portrait, .track]

    private let columns = Array(repeating: GridItem(.fixed(140), spacing: 0), count: 3)

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 0) {
                ForEach(images) { artwork in
                    if loading.contains(artwork) {
                        ProgressView()
                            .controlSize(.large)
                            .frame(width: 140, height: 140)
                            .accessibilityLabel("Loading " + artwork.rawValue)
                    } else {
                        tile(artwork)
                    }
                }
            }
        }
        .frame(width: 420, height: 350)
        .overlay {
            if images.isEmpty {
                VStack(spacing: 10) {
                    Text(appleTitle ? "Connect TMDB and search again for artwork." : "No images available for this title.")
                        .foregroundStyle(.secondary).font(.body)
                    if appleTitle { SettingsLink { Text("Settings…") } }
                }
            }
        }
        .scrollIndicators(.hidden)
        .onExitCommand { dismiss() }
        .task {
            guard images.contains(.portrait) else { return }
            // The offline demo resolves both pending thumbnails locally.
            for artwork in [Metadata.Artwork.portrait, .track] {
                do { try await Task.sleep(for: .milliseconds(600)) }
                catch { return }
                loading.remove(artwork)
            }
        }
    }

    private func tile(_ artwork: Metadata.Artwork) -> some View {
        Button {
            selection = artwork
            dismiss()
        } label: {
            ArtworkView(artwork: artwork)
                .frame(width: 124, height: images.contains(.racing) ? 70 : 124)
                .overlay {
                    if hovering == artwork || (artwork == selection && !images.contains(.racing)) {
                        Rectangle().strokeBorder(Color.accentColor, lineWidth: 2)
                    }
                }
                .frame(width: 140, height: 140)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in hovering = inside ? artwork : nil }
        .accessibilityLabel("Artwork \((images.firstIndex(of: artwork) ?? 0) + 1), \(artwork.rawValue)")
        .accessibilityAddTraits(selection == artwork ? .isSelected : [])
    }
}

#if DEBUG
struct LookupPreviews: PreviewProvider {
    static var previews: some View {
        Group {
            MetadataLookupPopover(query: "F1") { _ in }.previewDisplayName("Find a title")
            ArtworkPopover(selection: .constant(.racing)).previewDisplayName("Choose artwork")
        }
        .preferredColorScheme(.light)
        .previewLayout(.sizeThatFits)
    }
}
#endif
