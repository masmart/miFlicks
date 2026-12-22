import AVFoundation
import Foundation

enum AssetReader {
    static func read(_ url: URL) async throws -> FileInspection {
        let asset = AVURLAsset(url: url)
        var file = FileInspection()
        let tracks = try await asset.load(.tracks)
        guard !tracks.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        let time = try? await asset.load(.duration)
        if let duration = time {
            file.duration = FileInspection.timestamp(duration.seconds)
        }
        for track in tracks {
            try Task.checkCancellation()
            let type = track.mediaType
            let characteristics = (try? await track.load(.mediaCharacteristics)) ?? []
            guard [AVMediaType.video, .audio, .subtitle, .closedCaption, .text].contains(type) else { continue }
            let formats = try? await track.load(.formatDescriptions)
            let format = formats?.first
            let codec = format.map { codecName(CMFormatDescriptionGetMediaSubType($0)) } ?? "Unknown"
            // Plain QuickTime text tracks can carry chapter markers.
            if type == .text && !["Timed Text", "WebVTT"].contains(codec) { continue }
            let subtitle = type != .video && type != .audio
            if type == .video {
                let dimensions = format.map { CMVideoFormatDescriptionGetDimensions($0) }
                let fps = (try? await track.load(.nominalFrameRate)) ?? 0
                file.video(codec: codec, width: Int(dimensions?.width ?? 0),
                           height: Int(dimensions?.height ?? 0), rate: Double(fps))
                continue
            }
            let tag = try? await track.load(.extendedLanguageTag)
            let language = try? await track.load(.languageCode)
            let enabled = (try? await track.load(.isEnabled)) ?? true
            let fields = (try? await track.load(.commonMetadata)) ?? []
            let name = await title(in: fields)
            var channels = 0, sampleRate = 0.0
            if type == .audio, let format, let description = CMAudioFormatDescriptionGetStreamBasicDescription(format) {
                channels = Int(description.pointee.mChannelsPerFrame)
                sampleRate = description.pointee.mSampleRate
            }
            file.addTrack(subtitle: subtitle, codec: codec, language: tag ?? language, name: name,
                          channels: channels, sampleRate: sampleRate, enabled: enabled,
                          forced: characteristics.contains(.containsOnlyForcedSubtitles),
                          encoding: codec == "WebVTT" ? "Unicode (UTF-8)" : "Unknown")
        }
        let languages = Locale.preferredLanguages + ["en", "und"]
        var chapters = try? await asset.loadChapterMetadataGroups(bestMatchingPreferredLanguages: languages)
        if chapters?.isEmpty != false {
            let locales = try? await asset.load(.availableChapterLocales)
            if let locale = locales?.first {
                chapters = try? await asset.loadChapterMetadataGroups(withTitleLocale: locale,
                                                                     containingItemsWithCommonKeys: [.commonKeyTitle])
            }
        }
        if let groups = chapters {
            for group in groups {
                try Task.checkCancellation()
                let label = await title(in: group.items)
                file.addChapter(seconds: group.timeRange.start.seconds, title: label)
            }
        }
        let fields = (try? await asset.load(.commonMetadata)) ?? []
        for field in fields {
            guard let key = field.commonKey?.rawValue.lowercased(),
                  ["title", "description", "copyright", "creationdate", "software", "type"].contains(key),
                  let value = try? await field.load(.stringValue), !value.isEmpty else { continue }
            let mapped = ["creationdate": "creation", "software": "encoder", "type": "genre"][key] ?? key
            file.tags[mapped] = String(value.prefix(4096))
        }
        // iTunes container tags not covered by the common key space.
        let metadata = (try? await asset.load(.metadata)) ?? []
        for field in metadata {
            guard let identifier = field.identifier?.rawValue
                    .replacingOccurrences(of: "%A9", with: "©", options: .caseInsensitive),
                  let key = ["itsk/©cmt": "comment", "itsk/©gen": "genre", "itsk/©day": "date",
                             "itsk/©too": "encoder", "itsk/ldes": "description",
                             "itsk/desc": "description", "itsk/©enc": "encodedby"][identifier],
                  let value = try? await field.load(.stringValue), !value.isEmpty else { continue }
            file.tags[key] = String(value.prefix(4096))
        }
        return file
    }

    private static func title(in items: [AVMetadataItem]) async -> String? {
        for item in items where item.commonKey == .commonKeyTitle {
            let string = try? await item.load(.stringValue)
            if let value = string { return String(value.prefix(1024)) }
        }
        return nil
    }

    private static func codecName(_ code: FourCharCode) -> String {
        let bytes = [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: code >> $0) }
        let name = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return ["avc1": "H.264", "hvc1": "HEVC", "hev1": "HEVC", "mp4a": "AAC", "aac": "AAC",
                "ac-3": "Dolby Digital", "ec-3": "Dolby Digital Plus", "tx3g": "Timed Text",
                "wvtt": "WebVTT", "c608": "CEA-608", "c708": "CEA-708"][name] ?? name
    }
}
