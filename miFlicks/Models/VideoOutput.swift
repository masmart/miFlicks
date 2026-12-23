import Foundation

/// All presets use the same M4V container.
enum VideoPreset: String, CaseIterable, Identifiable {
    case apple = "Apple compatible"
    case uhd = "2160p", fullHD = "1080p", hd = "720p", sd = "480p"
    case uhdHQ = "2160p HQ", fullHDHQ = "1080p HQ", hdHQ = "720p HQ"
    case uhdHEVC = "2160p (HEVC)", fullHDHEVC = "1080p (HEVC)", hdHEVC = "720p (HEVC)"
    case uhdHQHEVC = "2160p HQ (HEVC)", fullHDHQHEVC = "1080p HQ (HEVC)", hdHQHEVC = "720p HQ (HEVC)"
    case universal = "Universal (Legacy)", iPod = "iPod (Legacy)", iPhone = "iPhone (Legacy)"
    case iPad = "iPad (Legacy)", appleTV = "Apple TV (Legacy)"
    case metadata = "Update Metadata", avc = "H.264", hevc = "HEVC"

    var id: Self { self }

    var symbol: String {
        switch self {
        case .apple, .universal: return "apple.logo"
        case .iPod: return "ipod"
        case .iPhone: return "iphone"
        case .iPad: return "ipad"
        case .appleTV: return "appletv.fill"
        case .metadata: return "tag"
        case .avc, .hevc: return "film"
        case .uhd, .uhdHQ, .uhdHEVC, .uhdHQHEVC: return "4k.tv.fill"
        default: return "tv.fill"
        }
    }

    var heightLimit: Int? {
        switch self {
        case .uhd, .uhdHQ, .uhdHEVC, .uhdHQHEVC: return 2160
        case .fullHD, .fullHDHQ, .fullHDHEVC, .fullHDHQHEVC: return 1080
        case .hd, .hdHQ, .hdHEVC, .hdHQHEVC, .iPad, .appleTV: return 720
        case .sd, .universal, .iPod, .iPhone: return 480
        case .apple, .metadata, .avc, .hevc: return nil
        }
    }

    func codec(for source: VideoStream) -> String {
        switch self {
        case .metadata: return source.codec
        case .apple: return source.codec == "HEVC" ? "HEVC" : "H.264"
        case .hevc, .uhdHEVC, .fullHDHEVC, .hdHEVC, .uhdHQHEVC, .fullHDHQHEVC, .hdHQHEVC:
            return "HEVC"
        default: return "H.264"
        }
    }

    var defaultProfile: String {
        switch self {
        case .iPod, .iPhone, .universal: return "Baseline"
        case .appleTV, .iPad: return "Main"
        default: return "High"
        }
    }

    func defaultLevel(for video: VideoStream) -> String {
        switch heightLimit ?? min(video.width, video.height) {
        case 1...480: return "3.0"
        case 481...720: return video.rate > 30 ? "3.2" : "3.1"
        case 1081...: return video.rate > 30 ? "5.2" : "5.1"
        default: return "4.2"
        }
    }
}

struct VideoStream: Equatable {
    var codec: String
    var width = 0
    var height = 0
    var rate = 0.0
    var name: String?
    var avcConfiguration: String?

    // In AVCDecoderConfigurationRecord the profile and level are bytes 1 and 3.
    static func profileLevel(_ bytes: [UInt8]) -> String? {
        guard bytes.count >= 4, bytes[0] == 1, bytes[3] > 0 else { return nil }
        let profiles: [UInt8: String] = [66: "Baseline", 77: "Main", 88: "Extended", 100: "High",
                                         110: "High 10", 122: "High 4:2:2", 244: "High 4:4:4"]
        guard let profile = profiles[bytes[1]] else { return nil }
        let value = Int(bytes[3])
        let level = value % 10 == 0 ? "\(value / 10)" : "\(value / 10).\(value % 10)"
        return profile + "@" + level
    }

    func outputSize(limit: Int?) -> (width: Int, height: Int)? {
        guard width > 0, height > 0, width <= 65536, height <= 65536 else { return nil }
        guard let limit else { return (width, height) }
        // Fit in the preset's bounding box, including rotated and widescreen sources.
        let longEdge = limit == 480 ? 854 : limit * 16 / 9
        let ratio = min(1.0, Double(longEdge) / Double(max(width, height)),
                        Double(limit) / Double(min(width, height)))
        guard ratio < 1 else { return (width, height) }
        func even(_ value: Int) -> Int { max(2, Int((Double(value) * ratio / 2).rounded()) * 2) }
        return (even(width), even(height))
    }

    func dimensions(limit: Int?) -> String? {
        guard let size = outputSize(limit: limit) else { return limit.map { "\($0)p" } }
        return "\(size.width) × \(size.height)"
    }

    func description(duration: String, output: OutputOptions? = nil) -> String {
        let target = output?.preset.codec(for: self) ?? codec
        var headline = target
        if target == "H.264" {
            if let output, output.preset != .metadata {
                headline += " (\(output.profile)@\(output.level(for: self)))"
            } else if let avcConfiguration {
                headline += " (\(avcConfiguration))"
            }
        }
        if output?.preset.rawValue.contains(" HQ") == true { headline += " HQ" }
        var values = [headline]
        if duration != "—" { values.append(duration) }
        if let size = dimensions(limit: output?.preset.heightLimit) { values.append(size) }
        if rate.isFinite && rate > 0 { values.append(String(format: "%.2f fps", rate)) }
        return values.joined(separator: ", ")
    }
}

extension OutputOptions {
    static let profiles = ["Automatic", "Baseline", "Main", "High"]
    static let levels = ["Automatic", "3.0", "3.1", "3.2", "4.0", "4.1", "4.2", "5.0", "5.1", "5.2", "6.0", "6.1", "6.2"]

    var profile: String { h264Profile ?? preset.defaultProfile }
    func level(for video: VideoStream) -> String { h264Level ?? preset.defaultLevel(for: video) }

    func copiesVideo(_ input: VideoStream) -> Bool {
        guard ["H.264", "HEVC"].contains(input.codec), preset.codec(for: input) == input.codec else { return false }
        switch preset {
        case .metadata:
            return true
        case .apple, .avc, .hevc, .uhd, .fullHD, .hd, .sd, .uhdHEVC, .fullHDHEVC, .hdHEVC:
            break
        default:
            // HQ and legacy presets explicitly change compression or compatibility.
            return false
        }
        if let limit = preset.heightLimit {
            guard let size = input.outputSize(limit: limit),
                  size.width == input.width, size.height == input.height else { return false }
        }
        if input.codec == "H.264" {
            let parts = input.avcConfiguration?.components(separatedBy: "@")
            if let sourceProfile = parts?.first, !["Baseline", "Main", "High"].contains(sourceProfile) {
                return false
            }
            if let h264Profile, h264Profile != parts?.first { return false }
            if let h264Level, Double(h264Level) != parts?.last.flatMap(Double.init) { return false }
        }
        return true
    }

    func copiesAudio(_ track: Track) -> Bool {
        let codec = String(track.input.prefix { $0 != "," })
        if codec == "AAC" { return true }
        guard ["Dolby Digital", "Dolby Digital Plus"].contains(codec) else { return false }
        switch preset {
        case .universal, .iPod, .iPhone, .iPad, .appleTV: return false
        default: return true
        }
    }
}

extension QueueItem {
    var exportTitle: String {
        if let custom = output.titleOverride?.nonempty { return custom }
        if metadata.kind == "TV Show", metadata.show.nonempty != nil,
           metadata.episodeNumber != nil { return displayName }
        return metadata.name.nonempty ?? filenameMetadata.name.nonempty ?? original.sourceName
    }

    var exportFilename: String {
        if case .completed(let result) = exportState { return result.url.lastPathComponent }
        let size = original.video?.outputSize(limit: output.preset.heightLimit)
        let quality = size.flatMap { M4VFile.quality(width: $0.width, height: $0.height) }
        return M4VFile.name(exportTitle, quality: quality)
    }

    var showsAVCOptions: Bool {
        guard let video = original.video else { return false }
        return output.preset != .metadata && output.preset.codec(for: video) == "H.264"
    }

    var plannedStream: String {
        guard let video = original.video, output.preset != .metadata else { return original.stream }
        if output.copiesVideo(video) { return video.description(duration: original.duration) + " · Copy" }
        return video.description(duration: original.duration, output: output)
    }
}
