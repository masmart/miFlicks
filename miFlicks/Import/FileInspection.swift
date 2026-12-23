import Foundation

/// Container facts stay independent of the remote record and its language.
struct FileInspection {
    var duration = "—"
    var videoStream: VideoStream?
    var stream: String { videoStream?.description(duration: duration) ?? "—" }
    var definition = ""
    var chapters: [Chapter] = []
    var tracks: [Track] = []
    var tags = [String: String]()
    var people: [PeopleField: [String]] = [:]
    var warning: String?

    static func read(_ url: URL) async -> FileInspection {
        guard url.isFileURL, !Task.isCancelled else { return FileInspection() }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                throw CocoaError(.fileReadUnsupportedScheme)
            }
            if ["mkv", "webm"].contains(url.pathExtension.lowercased()) {
                return try MatroskaReader.read(url)
            }
            return try await AssetReader.read(url)
        } catch {
            return FileInspection(warning: "Can’t read embedded tracks or chapters. Check the file format and access.")
        }
    }

    static func timestamp(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0, seconds < 1_000_000_000 else { return "—" }
        let ms = Int((seconds * 1000).rounded())
        return String(format: "%02d:%02d:%02d.%03d", ms / 3600000, ms / 60000 % 60,
                      ms / 1000 % 60, ms % 1000)
    }

    mutating func addChapter(seconds: Double, title: String?) {
        let time = Self.timestamp(seconds)
        guard time != "—" else { return }
        let label = title?.nonempty ?? String(format: "Chapter %02d", chapters.count + 1)
        chapters.append(Chapter(time: time, title: label))
    }

    mutating func video(codec: String, width: Int, height: Int, rate: Double = 0,
                        name: String? = nil, avcHeader: [UInt8] = []) {
        guard videoStream == nil else { return }
        videoStream = VideoStream(codec: codec, width: width, height: height, rate: rate,
                                  name: name?.nonempty, avcConfiguration: VideoStream.profileLevel(avcHeader))
        if width > 0 && height > 0 {
            let long = max(width, height), short = min(width, height)
            if long >= 3840 || short >= 2160 { definition = "4K" }
            else if long >= 1920 || short >= 1080 { definition = "HD 1080p" }
            else if long >= 1280 || short >= 720 { definition = "HD 720p" }
            else { definition = "SD" }
        }
    }

    static func language(_ code: String?) -> String {
        guard let tag = code?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              let base = tag.split(whereSeparator: { $0 == "-" || $0 == "_" }).first,
              !["und", "zxx", "unk", "unknown"].contains(String(base)) else { return "Unknown" }
        let aliases = ["per": "fa", "fas": "fa", "eng": "en", "ara": "ar", "fre": "fr",
                       "ger": "de", "chi": "zh", "dut": "nl", "gre": "el", "cze": "cs"]
        let key = aliases[String(base)] ?? String(base)
        return Locale(identifier: "en").localizedString(forLanguageCode: key) ?? tag
    }

    mutating func addTrack(subtitle: Bool, codec: String, language: String?, name: String?,
                           channels: Int = 0, sampleRate: Double = 0, enabled: Bool,
                           forced: Bool = false, encoding: String = "Unknown") {
        var labels = [codec]
        if channels > 0 { labels.append("\(channels) ch") }
        if sampleRate.isFinite && sampleRate > 0 { labels.append(String(format: "%.0f Hz", sampleRate)) }
        if duration != "—" { labels.append(duration) }
        let kind: Track.Kind = subtitle ? .subtitle : (channels > 2 ? .surround : .stereo)
        let input = labels.joined(separator: ", ")
        var track = Track(kind: kind, input: input, output: subtitle ? "" : input, enabled: enabled,
                          language: Self.language(language), encoding: encoding, forced: forced ? "Yes" : "No")
        let fallback = channels == 1 ? "Mono Audio" : (channels == 0 ? "Audio Track" : kind.rawValue)
        track.sourceLabel = name?.nonempty ?? (subtitle ? "Subtitle Track" : fallback)
        track.sourceIndex = tracks.filter { ($0.kind == .subtitle) == subtitle }.count
        tracks.append(track)
    }

    /// Available even when the network is offline. No file URL is retained.
    var embeddedMetadata: Metadata? {
        guard warning == nil, !tags.isEmpty || !definition.isEmpty || !people.isEmpty else { return nil }
        var info = Metadata(name: "")
        apply(to: &info)
        return info
    }

    mutating func setIndex(_ bytes: [UInt8], prefix: String) {
        guard bytes.count >= 6 else { return }
        let number = Int(bytes[2]) * 256 + Int(bytes[3])
        let count = Int(bytes[4]) * 256 + Int(bytes[5])
        if number > 0 { tags[prefix + " Number"] = String(number) }
        if count > 0 { tags[prefix + " Count"] = String(count) }
    }

    func apply(to metadata: inout Metadata) {
        metadata.people.merge(people) { _, embedded in embedded }
        metadata.definition = definition
        if let title = tags["title"]?.nonempty { metadata.name = title }
        if let genre = tags["genre"] { metadata.genre = genre }
        if let description = tags["description"] { metadata.synopsis = description }
        if let comment = tags["comment"] { metadata.comment = comment }
        if let show = tags["show"]?.nonempty { metadata.show = show }
        if let season = tags["season"] { metadata.season = season }
        if let episode = tags["episode"] { metadata.episode = episode }
        if !metadata.show.isEmpty || !metadata.episode.isEmpty { metadata.kind = "TV Show" }
        for key in Metadata.sortingFields {
            if let value = tags[key]?.nonempty { metadata.sorting[key] = value }
        }
        if let date = tags["date"] {
            metadata.releaseDate = date
            if metadata.year.isEmpty, date.count >= 4, Int(date.prefix(4)) != nil {
                metadata.year = String(date.prefix(4))
            }
        }
        for (tag, key) in ["encoder": "Encoding Tool", "copyright": "Copyright",
                           "creation": "Creation Date", "encodedby": "Encoded by"] {
            if let value = tags[tag] { metadata.advanced[key] = value }
        }
    }
}

extension Metadata {
    /// Preserve technical fields when switching providers or choosing a title manually.
    mutating func keepFileFields(from local: Metadata) {
        definition = local.definition
        for key in ["Encoding Tool", "Creation Date", "Copyright", "Encoded by"] {
            if let value = local.advanced[key] { advanced[key] = value }
        }
        sorting.merge(local.sorting) { current, existing in existing.nonempty ?? current }
        useDVDOrder = local.useDVDOrder
        if comment.isEmpty { comment = local.comment }
        if synopsis.isEmpty { synopsis = local.synopsis }
        if genre.isEmpty { genre = local.genre }
        if releaseDate.isEmpty { releaseDate = local.releaseDate }
        if year.isEmpty { year = local.year }
    }
}
