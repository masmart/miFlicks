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
                    .help("Preview output settings in Tracks. No files are converted.")
                }
                FormRow(label: "Destination") {
                    Choice(label: "Destination", value: $item.output.destination,
                           options: ["miFlicks Folder", "Source Folder", "Movies", "Desktop"], symbol: "folder.fill")
                }
                FormRow(label: "Filename") {
                    EntryField(label: "Filename", value: $item.output.filename)
                }
                FormRow(label: "") {
                    Check(label: "Delete Source Files", value: $item.output.deleteSource)
                        .help("Preview only. No files are deleted.")
                }
            }
            InspectorSection("TV", expanded: true) {
                FormRow(label: "") {
                    Check(label: "Add to TV app", value: $item.output.sendToTV)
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
