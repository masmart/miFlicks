import AppKit
import SwiftUI

struct MetadataLookupPopover: View {
    @State private var search: MetadataLookup
    @Environment(\.dismiss) private var dismiss
    let apply: (MetadataLookup.Match) -> Void

    init(query: String, showsOnly: Bool = false, apply: @escaping (MetadataLookup.Match) -> Void) {
        _search = State(initialValue: MetadataLookup(query: query, showsOnly: showsOnly))
        self.apply = apply
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                LookupSearchField(text: $search.query, move: { offset in
                    search.select(search.selection + offset)
                }, submit: confirm, cancel: { dismiss() })
                .frame(maxWidth: .infinity)
                .accessibilityLabel(search.showsOnly ? "Search shows" : "Search titles")

                Picker("Language", selection: $search.language) {
                    ForEach(MetadataLookup.Language.allCases, id: \.self) { language in
                        Text(language.rawValue).tag(language)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 128)
            }
            .frame(height: 24)

            results
                .frame(maxWidth: .infinity)
                .frame(height: 176)
                .background(.primary.opacity(0.035))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.12))
                        .allowsHitTesting(false)
                }

            HStack {
                Spacer()
                Button("OK", action: confirm)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(search.selected == nil)
            }
            .frame(height: 24)
        }
        .controlSize(.regular)
        .font(.system(size: 13))
        .padding(20)
        .frame(width: 420, height: 280)
        .onExitCommand { dismiss() }
    }

    @ViewBuilder private var results: some View {
        let matches = search.results
        if matches.isEmpty {
            Text("No matches").foregroundStyle(.secondary)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(matches.enumerated()), id: \.element.id) { index, match in
                            resultRow(match, at: index, isLast: index == matches.count - 1)
                                .id(match.id)
                        }
                    }
                    .padding(10)
                }
                .onChange(of: search.selection) { _, index in
                    if matches.indices.contains(index) { proxy.scrollTo(matches[index].id) }
                }
                .onChange(of: matches.map(\.id)) { _, ids in
                    if let first = ids.first { proxy.scrollTo(first, anchor: .top) }
                }
            }
        }
    }

    private func resultRow(_ match: MetadataLookup.Match, at index: Int, isLast: Bool) -> some View {
        let highlighted = search.selection == index
        return Button { search.select(index) } label: {
            HStack(spacing: 10) {
                Text(match.label).lineLimit(1)
                Spacer(minLength: 0)
                ZStack(alignment: .leading) {
                    Capsule().fill(.primary.opacity(0.10)).frame(width: 44)
                    Capsule().fill(Color.blue).frame(width: 44 * CGFloat(match.score))
                }
                .frame(height: 5)
                .accessibilityHidden(true)
            }
            .frame(height: 26)
            .overlay(alignment: .bottom) {
                if !isLast && !highlighted && index + 1 != search.selection {
                    Divider()
                }
            }
            .padding(.horizontal, 6)
            .background(.primary.opacity(highlighted ? 0.10 : 0), in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue("\(Int((match.score * 100).rounded())) percent match")
        .accessibilityAddTraits(highlighted ? .isSelected : [])
    }

    private func confirm() {
        guard let match = search.selected else { return }
        apply(match)
        dismiss()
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
    @Environment(\.dismiss) private var dismiss
    @State private var hovering: Metadata.Artwork?
    @State private var loading: Set<Metadata.Artwork> = [.portrait, .track]

    private let columns = Array(repeating: GridItem(.fixed(140), spacing: 0), count: 3)

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 0) {
                ForEach(Metadata.Artwork.allCases.filter { $0 != .none }) { artwork in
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
        .scrollIndicators(.hidden)
        .onExitCommand { dismiss() }
        .task {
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
                .frame(width: 124, height: 70)
                .overlay {
                    if hovering == artwork {
                        Rectangle().strokeBorder(Color.accentColor, lineWidth: 2)
                    }
                }
                .frame(width: 140, height: 140)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in hovering = inside ? artwork : nil }
        .accessibilityLabel(artwork.rawValue)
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
