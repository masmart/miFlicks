import SwiftUI

struct SettingsInspector: View {
    @Bindable var item: QueueItem
    private let labelWidth: CGFloat = 84
    private let folders = ["miFlicks Folder", "Source Folder", "Movies", "Desktop"]

    private func languages(subtitles: Bool) -> String {
        var seen = Set<String>()
        let list = item.tracks.filter { ($0.kind == .subtitle) == subtitles }
            .map(\.language).filter { seen.insert($0).inserted }
        return list.isEmpty ? "—" : list.joined(separator: ", ")
    }

    var body: some View {
        InspectorScroll(spacing: 24) {
            InspectorSection("General", expanded: true, contentSpacing: 12) {
                FormRow(label: "Preset", labelWidth: labelWidth) {
                    OutputMenu(label: "Preset", value: item.output.preset.rawValue,
                               symbol: item.output.preset.symbol) {
                        Picker("Preset", selection: $item.output.preset) {
                            ForEach(VideoPreset.allCases) { preset in
                                if preset == .metadata { Divider() }
                                Label(preset.rawValue, systemImage: preset.symbol).tag(preset)
                            }
                        }
                        .pickerStyle(.inline).labelsHidden()
                    }
                    .help("All presets produce a new .m4v file. See Tracks for codec details.")
                }
                FormRow(label: "Destination", labelWidth: labelWidth) {
                    destinationMenu
                }
                FormRow(label: "Filename", labelWidth: labelWidth) {
                    M4VNameField(item: item)
                }
                FormRow(label: "", labelWidth: labelWidth) {
                    Check(label: "Delete Source Files", value: $item.output.deleteSource)
                        .help("Move the original to Trash only after the final M4V is saved and verified.")
                }
            }
            InspectorSection("TV", expanded: true, contentSpacing: 12) {
                FormRow(label: "", labelWidth: labelWidth) {
                    Check(label: "Add to TV app", value: $item.output.sendToTV)
                        .help("Add the finished M4V to your TV library. macOS may ask for permission.")
                }
            }
            InspectorSection("Details", expanded: false, contentSpacing: 12) {
                Readout(label: "Source", value: item.original.sourceName, labelWidth: labelWidth)
                Readout(label: "Duration", value: item.original.duration, labelWidth: labelWidth)
                Readout(label: "Video", value: item.original.stream, labelWidth: labelWidth)
                Readout(label: "Output", value: item.plannedStream, labelWidth: labelWidth)
                Readout(label: "Chapters", value: String(item.chapters.count), labelWidth: labelWidth)
                Readout(label: "Audio", value: languages(subtitles: false), labelWidth: labelWidth)
                Readout(label: "Subtitles", value: languages(subtitles: true), labelWidth: labelWidth)
                Readout(label: "Tracks", value: String(item.tracks.count), labelWidth: labelWidth)
            }
        }
    }

    private var destinationMenu: some View {
        OutputMenu(label: "Destination", value: item.output.customFolder?.lastPathComponent ?? item.output.destination,
                   symbol: "folder.fill") {
            ForEach(folders, id: \.self) { name in
                Button {
                    item.output.destination = name
                    item.output.customFolder = nil
                } label: {
                    if item.output.customFolder == nil && item.output.destination == name {
                        Label(name, systemImage: "checkmark")
                    } else {
                        Text(name)
                    }
                }
            }
            Divider()
            Button("Choose Folder…") {
                if let folder = OutputOptions.chooseFolder(startingAt: item.output.customFolder,
                                                          message: "Save this video as M4V in the selected folder.") {
                    item.output.customFolder = folder
                }
            }
        }
        .help(item.output.customFolder?.path ?? "Confirm the output folder when encoding starts.")
    }
}

private struct OutputMenu<Contents: View>: View {
    let label: String
    let value: String
    let symbol: String
    @ViewBuilder var contents: () -> Contents

    var body: some View {
        Menu(content: contents) {
            HStack(spacing: 5) {
                Image(systemName: symbol).frame(width: 14)
                Text(value).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .padding(.leading, 7).padding(.trailing, 22)
            .frame(maxWidth: .infinity, minHeight: 24, maxHeight: 24, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).menuStyle(.borderlessButton).menuIndicator(.hidden)
        .frame(maxWidth: .infinity, minHeight: 24, maxHeight: 24, alignment: .leading)
        .background(.black.opacity(0.074), in: RoundedRectangle(cornerRadius: 5))
        .overlay(alignment: .trailing) {
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 9, weight: .semibold))
                .padding(.trailing, 7)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .foregroundStyle(.primary)
        .accessibilityLabel(label)
        .accessibilityValue(value)
    }
}

private struct M4VNameField: View {
    let item: QueueItem
    @FocusState private var focused: Bool
    @State private var draft: String?

    private var title: Binding<String> {
        Binding(get: {
            if focused { return draft ?? item.exportTitle }
            return item.exportFilename
        }, set: { value in
            draft = value
            item.output.titleOverride = value.nonempty
        })
    }

    var body: some View {
        HStack(spacing: 2) {
            TextField("Filename", text: title, prompt: Text("Use video title"))
                .textFieldStyle(.plain)
                .truncationMode(.middle)
                .focused($focused)
                .onChange(of: focused) { _, active in if !active { draft = nil } }
                .onSubmit { focused = false }
                .accessibilityLabel("Output filename")
            if focused { Text(".m4v").foregroundStyle(.secondary).fixedSize() }
        }
        .padding(.horizontal, 7)
        .frame(maxWidth: .infinity, minHeight: 24, maxHeight: 24)
        .background(FieldSurface(focused: focused))
        .help(item.exportFilename + "\nEdit the title or clear it to use metadata. Quality is set from the finished video.")
    }
}
