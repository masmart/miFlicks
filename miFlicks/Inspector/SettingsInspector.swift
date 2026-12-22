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
                    Choice(label: "Preset", value: $item.output.preset,
                           options: ["Apple compatible", "Update Metadata", "H.264", "HEVC", "iPhone", "iPad", "Apple TV"],
                           symbol: item.output.preset == "Apple compatible" ? "apple.logo" : "film")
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
                Readout(label: "Chapters", value: String(item.chapters.count))
                Readout(label: "Audio", value: languages(subtitles: false))
                Readout(label: "Subtitles", value: languages(subtitles: true))
                Readout(label: "Tracks", value: String(item.tracks.count))
            }
        }
    }
}
