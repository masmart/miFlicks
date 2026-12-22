import Foundation
import Observation

enum InspectorTab: String, CaseIterable, Identifiable {
    case settings = "Settings"
    case metadata = "Metadata"
    case chapters = "Chapters"
    case tracks = "Tracks"

    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .settings: return "slider.vertical.3"
        case .metadata: return "tag"
        case .chapters: return "list.number"
        case .tracks: return "film.stack"
        }
    }
}

struct OutputOptions {
    var preset = "Apple compatible"
    var destination = "miFlicks Folder"
    var filename: String
    var deleteSource = false
    var sendToTV = false
}

enum PeopleField: String, CaseIterable, Identifiable {
    case actors = "Actors"
    case directors = "Directors"
    case coDirectors = "Co-Directors"
    case producers = "Producers"
    case writers = "Screenwriters"
    case composers = "Composers"
    var id: Self { self }
}

struct Metadata {
    var name: String
    var year = ""
    var show = ""
    var kind = "Movie"
    var season = ""
    var episode = ""
    var tagline = ""
    var synopsis = ""
    var seasonSynopsis = ""
    var releaseDate = ""
    var albumRating = 0
    var rating = 0
    var genre = ""
    var contentRating = "None"
    var advisory = "None"
    var definition = ""
    var artwork: Artwork = .none
    var comment = ""
    var people: [PeopleField: [String]] = [:]
    var sorting: [String: String] = [:]
    var advanced: [String: String] = [:]

    enum Artwork: String, CaseIterable, Identifiable {
        case none = "No Artwork"
        case racing = "F1"
        case portrait = "F1 · Driver portrait"
        case grid = "F1 · Starting grid"
        case visor = "F1 · Silver visor"
        case helmet = "F1 · Green visor"
        case driver = "F1 · Helmet and logo"
        case cockpit = "F1 · Cockpit detail"
        case track = "F1 · Track detail"
        case closeup = "F1 · Driver close-up"
        case tv = "TV Sample"
        var id: Self { self }

        var imageName: String? {
            switch self {
            case .racing, .portrait: return "F1"
            case .grid, .track, .closeup: return "F1-Grid"
            case .visor: return "F1-Visor"
            case .helmet: return "F1-Helmet"
            case .driver, .cockpit: return "F1-Driver"
            case .none, .tv: return nil
            }
        }
    }
}

struct Chapter: Identifiable {
    let id = UUID()
    var time: String
    var title: String

    static func numbered(_ times: [String]) -> [Chapter] {
        times.enumerated().map { index, time in
            Chapter(time: time, title: String(format: "Chapter %02d", index + 1))
        }
    }
}

struct Track: Identifiable {
    enum Kind: String, CaseIterable, Identifiable {
        case stereo = "Stereo Audio"
        case surround = "Surround Audio"
        case subtitle = "Subtitle Track"
        var id: Self { self }
    }

    let id = UUID()
    let kind: Kind
    let input: String
    var output = ""
    var enabled = true
    var language = "English"
    var encoding = "Unicode (UTF-8)"
    var linkedTrack: UUID?
    var forced = "No"

    static func example(_ kind: Kind) -> Track {
        switch kind {
        case .stereo:
            return Track(kind: .stereo, input: "AAC (LC), stereo, 02:35:17.248, 160 kbps",
                         output: "AAC, 2 ch, 160kbps, 48000Hz")
        case .surround:
            let ac3 = "Dolby Digital (AC-3), 02:35:17.248, 6 ch"
            return Track(kind: .surround, input: ac3, output: ac3, enabled: false)
        case .subtitle:
            return Track(kind: .subtitle, input: "3GPP, 02:35:18.310")
        }
    }
}

struct VideoDraft {
    let sourceName: String
    var metadata: Metadata
    var chapterTimes: [String] = []
    var duration = "—"
    var stream = "—"
    var sampleTracks: Bool = false

    // Only the basename enters the mock queue. We never keep a file URL or open the video.
    static func placeholder(for filename: String) -> VideoDraft {
        let title = (filename as NSString).deletingPathExtension
        return VideoDraft(sourceName: filename, metadata: Metadata(name: title))
    }

    static var film: VideoDraft {
        var info = Metadata(name: "F1", year: "2025")
        info.tagline = "Let's ride."
        info.synopsis = "Racing legend Sonny Hayes is coaxed out of retirement to lead a struggling Formula 1 team—and mentor a young teammate."
        info.releaseDate = "6/25/25"
        info.rating = 4
        info.genre = "Action"
        info.contentRating = "PG-13"
        info.definition = "4K"
        info.artwork = .racing
        info.comment = "F1 (2025)\nSample metadata for the miFlicks interface."
        info.people = [
            .actors: ["Brad Pitt", "Damson Idris", "Javier Bardem", "Kerry Condon", "Tobias Menzies"],
            .directors: ["Joseph Kosinski"],
            .producers: ["Lewis Hamilton", "Joseph Kosinski", "Chad Oman", "Jerry Bruckheimer", "Brad Pitt"]
        ]
        info.advanced = ["Content ID": "911430", "Creation Date": "12/21/26", "Encoding Tool": "miFlicks 0.1"]
        return VideoDraft(
            sourceName: "F1.mkv", metadata: info,
            chapterTimes: [
                "00:00:00.000", "00:12:33.795", "00:20:37.862", "00:31:43.110",
                "00:39:03.675", "00:50:21.227", "01:00:11.942", "01:09:59.028",
                "01:20:14.268", "01:28:51.243", "01:41:04.809", "01:49:14.339",
                "01:59:51.768", "02:08:19.514", "02:18:47.650", "02:27:56.030"
            ],
            duration: "02:35:18.309", stream: "HEVC (Main 10), 02:35:18.309, 44 Mbps", sampleTracks: true
        )
    }

    static var episode: VideoDraft {
        var info = Metadata(name: "First Light", year: "2026")
        info.show = "The Night Shift"
        info.kind = "TV Show"
        info.season = "1"
        info.episode = "2"
        info.definition = "HD 1080p"
        info.artwork = .tv
        info.synopsis = "An observatory crew follows an unexpected signal across the night sky."
        return VideoDraft(sourceName: "The.Night.Shift.S01E02.mp4", metadata: info,
                          chapterTimes: ["00:00:00.000", "00:01:52.100", "00:17:22.480"],
                          duration: "00:41:12.000", stream: "H.264, 00:41:12.000, 8 Mbps")
    }
}

@Observable
final class QueueItem: Identifiable {
    let id = UUID()
    let original: VideoDraft
    var loading: Bool
    var output: OutputOptions
    var metadata: Metadata
    var chapters: [Chapter]
    var tracks: [Track] = []
    var fastStart = false
    var largeFile = true

    init(_ draft: VideoDraft, loading: Bool = false) {
        original = draft
        self.loading = loading
        metadata = draft.metadata
        let stem = (draft.sourceName as NSString).deletingPathExtension
        output = OutputOptions(filename: stem + ".m4v")
        chapters = Chapter.numbered(draft.chapterTimes)
        if draft.sampleTracks {
            let stereo = Track.example(.stereo)
            var surround = Track.example(.surround)
            surround.linkedTrack = stereo.id
            let languages = ["Arabic", "Danish", "Dutch", "French", "German", "Italian",
                             "Japanese", "Persian", "Portuguese", "Spanish", "Turkish"]
            tracks = [stereo, surround, .example(.subtitle),
                      Track(kind: .subtitle, input: "3GPP, 02:30:26.417", enabled: false)]
            tracks += languages.map {
                Track(kind: .subtitle, input: "3GPP, 02:35:18.310", enabled: false, language: $0)
            }
        }
    }

    var displayName: String {
        metadata.name.isEmpty ? original.sourceName : metadata.name
    }

    func removeTrack(id: UUID) {
        tracks.removeAll { $0.id == id }
        for index in tracks.indices where tracks[index].linkedTrack == id {
            tracks[index].linkedTrack = nil
        }
    }
}
