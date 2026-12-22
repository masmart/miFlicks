import SwiftUI

struct MetadataInspector: View {
    @Bindable var item: QueueItem
    @State private var resetPresented = false
    @State private var search: Lookup?
    @State private var filter = ""

    private enum Lookup: String, Identifiable {
        case name = "Name"
        case show = "Show"
        case artwork = "Artwork"
        var id: Self { self }
    }

    private let labelWidth: CGFloat = 168

    var body: some View {
        VStack(spacing: 0) {
            InspectorScroll {
                InspectorSection("General", expanded: true) {
                    basicFields
                    classification
                }
                InspectorSection("Cast & Crew", expanded: true) {
                    ForEach(PeopleField.allCases) { field in
                        row(field.rawValue, top: true) {
                            PeopleEditor(role: field.rawValue, names: Binding(
                                get: { item.metadata.people[field] ?? [] },
                                set: { item.metadata.people[field] = $0 }
                            ))
                        }
                    }
                }
                InspectorSection("Sorting", expanded: false) {
                    ForEach(["Sort Name", "Sort Show", "Sort Artist", "Sort Album", "Sort Composer"], id: \.self) { key in
                        text(key, dictionary(\.sorting, key))
                    }
                }
                InspectorSection("Advanced", expanded: true) { advanced }
            }
            InspectorFooter {
                IconButton("arrow.clockwise", "Reset metadata") { resetPresented = true }
                    .confirmationDialog("Restore metadata for this video?", isPresented: $resetPresented) {
                        Button("Restore Original Metadata", role: .destructive) {
                            item.metadata = item.original.metadata
                        }
                        Button("Cancel", role: .cancel) {}
                    }
                Spacer()
                InspectorMenu {
                    Button("Choose Sample Artwork…") { showLookup(.artwork) }
                    Button("Remove Artwork") { item.metadata.artwork = .none }
                        .disabled(item.metadata.artwork == .none)
                    Divider()
                    Button("Reset Metadata…") { resetPresented = true }
                }
            }
        }
        .sheet(item: $search) { target in
            lookupSheet(target)
        }
    }

    @ViewBuilder private var basicFields: some View {
        searchRow(.name, value: $item.metadata.name)
        searchRow(.show, value: $item.metadata.show)
        pick("Video Kind", $item.metadata.kind, ["Movie", "TV Show", "Music Video", "Home Video", "Short Film"])
        text("Season Number", $item.metadata.season)
        text("Episode Number", $item.metadata.episode)
        text("Tagline", $item.metadata.tagline)
        multiline("Description", $item.metadata.synopsis)
        multiline("Season Description", $item.metadata.seasonSynopsis)
    }

    @ViewBuilder private var classification: some View {
        text("Release Date", $item.metadata.releaseDate)
        row("Album Rating") { Stars(label: "Album Rating", value: $item.metadata.albumRating) }
        row("Rating") { Stars(label: "Rating", value: $item.metadata.rating) }
        pick("Genre", $item.metadata.genre, ["", "Action", "Adventure", "Animation", "Comedy", "Crime",
                                             "Documentary", "Drama", "Family", "Fantasy", "Horror", "Romance", "Sci-Fi", "Thriller"])
        pick("Content Rating", $item.metadata.contentRating, ["None", "G", "PG", "PG-13", "R", "NC-17", "TV-PG", "TV-14", "TV-MA"])
        pick("Advisory Rating", $item.metadata.advisory, ["None", "Clean", "Explicit"])
        pick("Definition", $item.metadata.definition, ["", "SD", "HD 720p", "HD 1080p", "4K"])
        row("Artwork", top: true) {
            HStack(alignment: .top, spacing: 4) {
                Button { showLookup(.artwork) } label: {
                    ArtworkView(artwork: item.metadata.artwork)
                        .frame(width: 106, height: 60).clipped()
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Change artwork")
                Spacer(minLength: 0)
                lookupButton(.artwork)
            }
        }
        multiline("Comment", $item.metadata.comment)
    }

    @ViewBuilder private var advanced: some View {
        ForEach(["Artist ID", "Composer ID", "Content ID", "Episode ID"], id: \.self) { key in
            text(key, dictionary(\.advanced, key))
        }
        pick("Genre ID", dictionary(\.advanced, "Genre ID"), ["", "4401", "4402", "4403", "4404", "4405", "4406"])
        pick("Genre Type", dictionary(\.advanced, "Genre Type"), ["", "Movie", "TV Show", "Music"])
        text("iTunes Account", dictionary(\.advanced, "iTunes Account"))
        pick("iTunes Country", dictionary(\.advanced, "iTunes Country"), ["", "United States", "Canada", "United Kingdom", "France", "Germany", "Japan"])
        ForEach(["Playlist ID", "Purchase Date", "Creation Date", "First Air Date", "Copyright",
                 "Encoded by", "Encoding Tool", "XID"], id: \.self) { key in
            text(key, dictionary(\.advanced, key))
        }
        multiline("Tags", dictionary(\.advanced, "Tags"))
    }

    private func dictionary(_ path: WritableKeyPath<Metadata, [String: String]>, _ key: String) -> Binding<String> {
        Binding(get: { item.metadata[keyPath: path][key] ?? "" },
                set: { item.metadata[keyPath: path][key] = $0 })
    }

    private func row<V: View>(_ label: String, top: Bool = false,
                              @ViewBuilder _ content: @escaping () -> V) -> some View {
        FormRow(label: label, labelWidth: labelWidth, top: top, content: content)
    }

    private func text(_ label: String, _ value: Binding<String>) -> some View {
        row(label) { EntryField(label: label, value: value) }
    }

    private func multiline(_ label: String, _ value: Binding<String>) -> some View {
        row(label, top: true) { MultiField(label: label, value: value) }
    }

    private func pick(_ label: String, _ value: Binding<String>, _ options: [String]) -> some View {
        row(label) { Choice(label: label, value: value, options: options) }
    }

    private func searchRow(_ lookup: Lookup, value: Binding<String>) -> some View {
        row(lookup.rawValue) {
            HStack(spacing: 3) {
                EntryField(label: lookup.rawValue, value: value)
                lookupButton(lookup)
            }
        }
    }

    private func lookupButton(_ target: Lookup) -> some View {
        IconButton("magnifyingglass.circle.fill", "Find " + target.rawValue, width: 17, size: 11) {
            showLookup(target)
        }
    }

    private func showLookup(_ target: Lookup) {
        filter = ""
        search = target
    }

    private func lookupSheet(_ target: Lookup) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(target == .artwork ? "Choose Sample Artwork" : "Find Sample Metadata").font(.headline)
            TextField("Filter samples", text: $filter).textFieldStyle(.roundedBorder)
            let choices = [VideoDraft.film, .episode].filter {
                let info = $0.metadata
                return filter.isEmpty || (info.name + " " + info.show).localizedCaseInsensitiveContains(filter)
            }
            if choices.isEmpty {
                Text("No matching sample").foregroundStyle(.secondary)
            }
            ForEach(choices, id: \.sourceName) { draft in
                Button {
                    if target == .artwork { item.metadata.artwork = draft.metadata.artwork }
                    else { item.metadata = draft.metadata }
                    search = nil
                } label: {
                    HStack(spacing: 12) {
                        ArtworkView(artwork: draft.metadata.artwork).frame(width: 96, height: 54)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(draft.metadata.show.isEmpty ? draft.metadata.name : draft.metadata.show)
                                .fontWeight(.medium)
                            Text(draft.metadata.kind + " · " + draft.year).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Divider()
            HStack {
                Text(target == .artwork ? "Changes artwork only." : "Replaces this item’s metadata.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { search = nil }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20).frame(width: 350)
    }
}

private struct Stars: View {
    let label: String
    @Binding var value: Int
    @State private var hover: Int?

    var body: some View {
        HStack(spacing: 0) {
            ForEach(1...5, id: \.self) { score in
                Button { value = score == value ? 0 : score } label: {
                    Image(systemName: score <= (hover ?? value) ? "star.fill" : "circle.fill")
                        .font(.system(size: score <= (hover ?? value) ? 10 : 2))
                        .frame(width: 13, height: 18).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { inside in hover = inside ? score : nil }
                .accessibilityLabel("\(label) \(score) of 5")
            }
        }
        .foregroundStyle(.secondary)
    }
}

private struct PeopleEditor: View {
    let role: String
    @Binding var names: [String]
    @State private var draft = ""
    @State private var editor = false

    var body: some View {
        Button {
            draft = names.joined(separator: "\n")
            editor = true
        } label: {
            VStack(alignment: .leading, spacing: 1) {
                ForEach(Array(names.prefix(5).enumerated()), id: \.offset) { _, name in
                    Text(name).lineLimit(1)
                        .padding(.horizontal, 10)
                        .frame(height: 13)
                        .background(Color.accentColor.opacity(0.23), in: RoundedRectangle(cornerRadius: 2))
                }
            }
            .padding(.horizontal, 9).padding(.vertical, 3)
            .frame(maxWidth: .infinity, minHeight: 76, maxHeight: 76, alignment: .topLeading)
            .background(FieldSurface()).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(names.isEmpty ? "Edit \(role)" : names.joined(separator: ", "))
        .accessibilityLabel("Edit " + role)
        .popover(isPresented: $editor) {
            VStack(alignment: .leading, spacing: 8) {
                Text(role).font(.headline)
                Text("One name per line").font(.caption).foregroundStyle(.secondary)
                TextEditor(text: $draft).frame(height: 124).font(.body)
                HStack {
                    Spacer()
                    Button("Cancel") { editor = false }.keyboardShortcut(.cancelAction)
                    Button("Done") {
                        names = draft.components(separatedBy: .newlines)
                            .map { $0.trimmingCharacters(in: .whitespaces) }
                            .filter { !$0.isEmpty }
                        editor = false
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(14).frame(width: 230)
        }
    }
}
