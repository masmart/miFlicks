import AppKit
import SwiftUI

struct SettingsInspector: View {
    @Bindable var item: QueueItem

    private func languages(subtitles: Bool) -> String {
        var seen = Set<String>()
        let list = item.tracks.filter { ($0.kind == .subtitle) == subtitles }
            .map(\.language).filter { seen.insert($0).inserted }
        return list.isEmpty ? "—" : list.joined(separator: ", ")
    }

    var body: some View {
        InspectorScroll {
            InspectorSection("General", expanded: true) {
                FormRow(label: "Preset") {
                    Picker("Preset", selection: $item.output.preset) {
                        ForEach(VideoPreset.allCases) { preset in
                            if preset == .metadata { Divider() }
                            Label(preset.rawValue, systemImage: preset.symbol).tag(preset)
                        }
                    }
                    .labelsHidden().pickerStyle(.menu).controlSize(.small)
                    .frame(maxWidth: .infinity)
                    .help("All presets produce a new .m4v file. See Tracks for codec details.")
                }
                FormRow(label: "Destination") {
                    Menu {
                        ForEach(["miFlicks Folder", "Source Folder", "Movies", "Desktop"], id: \.self) { name in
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
                    } label: {
                        Label(item.output.customFolder?.lastPathComponent ?? item.output.destination,
                              systemImage: "folder.fill").lineLimit(1).truncationMode(.middle)
                    }
                    .controlSize(.small)
                    .help(item.output.customFolder?.path ?? "Confirm the output folder when encoding starts.")
                }
                FormRow(label: "Filename") {
                    M4VNameField(filename: $item.output.filename)
                }
                FormRow(label: "") {
                    Check(label: "Delete Source Files", value: $item.output.deleteSource)
                        .disabled(true).help("Original files are always kept.")
                }
            }
            InspectorSection("TV", expanded: true) {
                FormRow(label: "") {
                    Check(label: "Add to TV app", value: $item.output.sendToTV)
                        .disabled(true).help("Open the exported M4V in TV from Finder.")
                }
            }
            InspectorSection("Details", expanded: false) {
                Readout(label: "Source", value: item.original.sourceName)
                Readout(label: "Duration", value: item.original.duration)
                Readout(label: "Video", value: item.original.stream)
                Readout(label: "Output", value: item.plannedStream)
                Readout(label: "Chapters", value: String(item.chapters.count))
                Readout(label: "Audio", value: languages(subtitles: false))
                Readout(label: "Subtitles", value: languages(subtitles: true))
                Readout(label: "Tracks", value: String(item.tracks.count))
            }
        }
    }
}

private struct M4VNameField: View {
    @Binding var filename: String
    @FocusState private var focused: Bool
    @State private var draft = ""

    var body: some View {
        HStack(spacing: 3) {
            TextField("Filename", text: $draft, prompt: Text("Video"))
                .textFieldStyle(.plain)
                .focused($focused)
                .onAppear { reset() }
                .onChange(of: draft) { _, value in
                    if focused { filename = M4VFile.name(value) }
                }
                .onChange(of: focused) { _, active in if !active { reset() } }
                .onSubmit { focused = false }
            Text(".m4v").foregroundStyle(.secondary).fixedSize()
        }
        .padding(.horizontal, 6).frame(height: 20)
        .background(FieldSurface(focused: focused))
        .help(filename)
    }

    private func reset() { draft = String(M4VFile.name(filename).dropLast(4)) }
}
