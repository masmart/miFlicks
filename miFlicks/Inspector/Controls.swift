import SwiftUI

struct InspectorContent: View {
    @Bindable var item: QueueItem
    let tab: InspectorTab

    var body: some View {
        Group {
            switch tab {
            case .settings: SettingsInspector(item: item)
            case .metadata: MetadataInspector(item: item)
            case .chapters: ChaptersInspector(item: item)
            case .tracks: TracksInspector(item: item)
            }
        }
        .font(.system(size: 11.5))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

struct InspectorScroll<Content: View>: View {
    var spacing: CGFloat = 37
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: spacing) {
                content()
            }
            .padding(.top, 13).padding(.bottom, 22)
            .padding(.leading, 14).padding(.trailing, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct InspectorSection<Content: View>: View {
    let title: String
    let contentSpacing: CGFloat
    let collapsible: Bool
    let removeDisabled: Bool
    var remove: (() -> Void)?
    @State private var expanded: Bool
    @ViewBuilder let content: () -> Content

    init(_ title: String, expanded: Bool? = nil, contentSpacing: CGFloat = 21, removeDisabled: Bool = false, remove: (() -> Void)? = nil,
         @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.contentSpacing = contentSpacing
        self.collapsible = expanded != nil
        _expanded = State(initialValue: expanded ?? true)
        self.removeDisabled = removeDisabled
        self.remove = remove
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: contentSpacing) {
            HStack(spacing: 0) {
                if collapsible {
                    Button {
                        withAnimation(.easeOut(duration: 0.13)) { expanded.toggle() }
                    } label: {
                        HStack(spacing: 0) {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .semibold))
                                .rotationEffect(.degrees(expanded ? 90 : 0))
                                .frame(width: 10, alignment: .leading)
                                .padding(.trailing, 11)
                            Text(title)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(expanded ? "Expanded" : "Collapsed")
                } else {
                    Text(title).lineLimit(1).truncationMode(.tail).help(title).padding(.leading, 21)
                }
                Spacer(minLength: 0)
                if let remove {
                    IconButton("minus", "Remove " + title, width: 34, size: 9, action: remove).disabled(removeDisabled)
                }
            }
            .frame(height: 16)
            .font(.system(size: 12.5, weight: .bold))
            .foregroundStyle(.secondary)
            if expanded {
                VStack(alignment: .leading, spacing: 8) { content() }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct FormRow<Content: View>: View {
    let label: String
    var labelWidth: CGFloat = 102
    var top = false
    var baseline = false
    @ViewBuilder var content: () -> Content

    var body: some View {
        HStack(alignment: top ? .top : (baseline ? .firstTextBaseline : .center), spacing: 6) {
            Text(label)
                .foregroundStyle(.primary.opacity(0.82))
                .lineLimit(1).minimumScaleFactor(0.86)
                .frame(width: labelWidth, alignment: .trailing)
                .padding(.top, top ? 3 : 0)
                .accessibilityHidden(true)
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 20)
    }
}

struct EntryField: View {
    let label: String
    @Binding var value: String
    @FocusState private var focused: Bool

    var body: some View {
        TextField(label, text: $value, prompt: Text(""))
            .textFieldStyle(.plain)
            .focused($focused)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 20, maxHeight: 20)
            .background(FieldSurface(focused: focused))
            .accessibilityLabel(label)
    }
}

struct MultiField: View {
    let label: String
    @Binding var value: String
    @FocusState private var focused: Bool

    var body: some View {
        // TextEditor has no natural height. Size it from hidden text, then scroll past the limit.
        Text(value + " ")
            .font(.system(size: 11.5))
            .padding(.vertical, 5).padding(.leading, 6).padding(.trailing, 20)
            .frame(maxWidth: .infinity, minHeight: 76, maxHeight: 190, alignment: .topLeading)
            .hidden()
            .overlay {
                TextEditor(text: $value)
                    .scrollContentBackground(.hidden)
                    .font(.system(size: 11.5))
                    .focused($focused)
                    .padding(.vertical, 3).padding(.horizontal, 1)
            }
            .background(FieldSurface(focused: focused))
            .accessibilityLabel(label)
    }
}

struct FieldSurface: View {
    var focused = false

    var body: some View {
        RoundedRectangle(cornerRadius: 4)
            .fill(.black.opacity(0.046))
            .overlay {
                if focused {
                    RoundedRectangle(cornerRadius: 4).strokeBorder(Color.accentColor.opacity(0.8), lineWidth: 1.5)
                }
            }
    }
}

struct Choice: View {
    let label: String
    @Binding var value: String
    let options: [String]
    var symbol: String?

    var body: some View {
        Menu {
            ForEach(options, id: \.self) { option in
                Button {
                    value = option
                } label: {
                    if option == value {
                        Label(option.isEmpty ? "Unset" : option, systemImage: "checkmark")
                    } else {
                        Text(option.isEmpty ? "Unset" : option)
                    }
                }
            }
        } label: {
            HStack(spacing: 3) {
                if let symbol { Image(systemName: symbol).font(.system(size: 11)) }
                Text(value).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .semibold))
            }
            .padding(.horizontal, 7)
            .frame(maxWidth: .infinity, minHeight: 20, maxHeight: 20)
            .background(.black.opacity(0.074), in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).menuStyle(.borderlessButton).menuIndicator(.hidden)
        .foregroundStyle(.primary)
        .accessibilityLabel(label)
        .accessibilityValue(value)
    }
}

struct Check: View {
    let label: String
    @Binding var value: Bool

    var body: some View {
        Toggle(label, isOn: $value).toggleStyle(.checkbox)
            .controlSize(.small).font(.system(size: 11.5))
            .lineLimit(1)
    }
}

struct IconButton: View {
    let symbol: String
    let label: String
    let width: CGFloat
    let size: CGFloat
    let action: () -> Void
    @State private var hovered = false

    init(_ symbol: String, _ label: String, width: CGFloat = 40, size: CGFloat = 13,
         action: @escaping () -> Void) {
        self.symbol = symbol
        self.label = label
        self.width = width
        self.size = size
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size))
                .frame(width: width, height: min(28, width))
                .foregroundStyle(.secondary)
                .background(.black.opacity(hovered ? 0.06 : 0), in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
        .onHover { hovered = $0 }
    }
}

struct InspectorFooter<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        HStack(spacing: 0, content: content)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: Layout.footer, maxHeight: Layout.footer)
    }
}

struct InspectorMenu<Content: View>: View {
    var symbol = "ellipsis.circle"
    var label = "More options"
    @ViewBuilder var content: () -> Content

    var body: some View {
        Menu(content: content) {
            Image(systemName: symbol).font(.system(size: 13))
                .foregroundStyle(.secondary).frame(width: 40, height: 28)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .frame(width: 40)
        .help(label)
        .accessibilityLabel(label)
    }
}

struct Readout: View {
    var label: String
    var value: String
    var labelWidth: CGFloat = 102

    var body: some View {
        FormRow(label: label, labelWidth: labelWidth, baseline: true) {
            Text(value).lineLimit(3).truncationMode(.tail).help(value)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(label + " " + value)
        }
    }
}

/// Prefer the two working languages in both the lookup and settings pickers.
struct LanguageOptions: View {
    var body: some View {
        Text(CatalogLanguage.english.rawValue).tag(CatalogLanguage.english)
        Text(CatalogLanguage.persian.rawValue).tag(CatalogLanguage.persian)
        Divider()
        ForEach(CatalogLanguage.allCases.filter { $0 != .english && $0 != .persian }, id: \.self) { option in
            Text(option.rawValue).tag(option)
        }
    }
}
