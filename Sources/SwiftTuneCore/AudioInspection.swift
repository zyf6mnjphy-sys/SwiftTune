import Foundation

/// Separate from download/preview status: reading a manifest never makes a row playable.
public enum AudioInspection: Equatable, Sendable {
    case pending, checking, complete, unavailable(String)
}

public extension QualityCandidate {
    var supportsInspection: Bool {
        [.youtube, .soundcloud, .bilibili].contains(source) &&
        directAudioURL == nil && source.accepts(sourceURL)
    }
    var needsInspection: Bool {
        supportsInspection && status == .candidate && inspection == .pending &&
        (audioCodec.isEmpty || bitrateKbps <= 0 || sampleRateHz <= 0)
    }

    var qualityLabel: String {
        if let preview { return "实测 · " + AudioQuality.summary(preview.metadata) }
        var parts: [String] = []
        if !audioCodec.isEmpty {
            let codec = audioCodec.uppercased()
            parts.append(codec.hasPrefix("MP4A.40.") ? "AAC" : codec)
        }
        if bitrateKbps > 0 { parts.append("约\(bitrateKbps)k") }
        if sampleRateHz > 0 { parts.append(String(format: "%.1f kHz", Double(sampleRateHz) / 1000)) }
        if !parts.isEmpty { return parts.joined(separator: " · ") }
        if case .downloading = status { return "准备试听…" }
        if inspection == .checking { return "探测中…" }
        if case .unavailable(let reason) = inspection { return reason }
        return needsInspection ? "等待探测" : "暂无音轨信息"
    }

    // Only merge technical fields; a late response must not replace a preview
    // or restore a row that was skipped while the request was in flight.
    mutating func applyInspection(_ result: QualityCandidate) {
        guard id == result.id, status == .candidate else { return }
        if !result.audioCodec.isEmpty { audioCodec = result.audioCodec }
        if result.bitrateKbps > 0 { bitrateKbps = result.bitrateKbps }
        if result.sampleRateHz > 0 { sampleRateHz = result.sampleRateHz }
        if result.fileSizeBytes > 0 { fileSizeBytes = result.fileSizeBytes }
        if result.duration > 0 {
            duration = result.duration
            durationDeltaSeconds = originalDuration > 0 ? duration - originalDuration : 0
        }
        inspection = result.inspection
    }
}

extension PublicAudioSearch {
    static func inspectionArguments(_ url: URL) -> [String] {
        // Use the same selection as prepare(), emitting only public metadata.
        let fields = "%(.{title,uploader,channel,duration,acodec,abr,asr,vcodec,tbr,filesize,filesize_approx})j"
        return ["--ignore-config", "--no-playlist", "--simulate", "--skip-download", "--no-warnings",
                "-f", "bestaudio/best", "--print", fields, "--socket-timeout", "8", "--retries", "0",
                "--extractor-retries", "0", "--", url.absoluteString]
    }

    public static func inspectionFailure(_ error: Error) -> AudioInspection {
        switch warning(error) {
        case "超时跳过": return .unavailable("探测超时")
        case "限流跳过": return .unavailable("平台限流")
        case "未安装 yt-dlp": return .unavailable("未安装 yt-dlp")
        default: return .unavailable("探测失败")
        }
    }
}
