import Foundation

public enum AudioCandidateSource: String, Codable, CaseIterable, Identifiable, Sendable {
    case youtube, archiveOrg, soundcloud, bilibili, directURL, localFile
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .youtube: return "YouTube"
        case .archiveOrg: return "Archive FLAC"
        case .soundcloud: return "SoundCloud"
        case .bilibili: return "B 站"
        case .directURL: return "直链"
        case .localFile: return "本地"
        }
    }
    public static let searchable: [Self] = [.youtube, .archiveOrg, .soundcloud, .bilibili]
    public static let defaults = Set(searchable)
    public var searchPrefix: String? {
        switch self { case .youtube: return "ytsearch8:"; case .soundcloud: return "scsearch6:"; case .bilibili: return "bilisearch6:"; default: return nil }
    }
    public static func classify(_ url: URL) -> Self {
        if url.isFileURL { return .localFile }
        let host = url.host?.lowercased() ?? ""
        if host == "youtu.be" || host == "youtube.com" || host.hasSuffix(".youtube.com") { return .youtube }
        if host == "soundcloud.com" || host.hasSuffix(".soundcloud.com") { return .soundcloud }
        if host == "archive.org" || host.hasSuffix(".archive.org") { return .archiveOrg }
        if BilibiliService.isPublicBilibiliURL(url) { return .bilibili }
        return .directURL
    }
    public func accepts(_ url: URL) -> Bool {
        guard PublicAudioSearch.isHTTPURL(url) else { return false }
        return self == .directURL || Self.classify(url) == self
    }
}

public struct QualitySourceStatus: Equatable, Sendable, Identifiable {
    public var source: AudioCandidateSource
    public var count: Int
    public var warning: String?
    public var id: AudioCandidateSource { source }
    public init(source: AudioCandidateSource, count: Int = 0, warning: String? = nil) {
        self.source = source; self.count = count; self.warning = warning
    }
    public var label: String {
        if let warning { return "\(source.label) · \(warning)" }
        return "\(source.label) (\(count))"
    }
}
public struct QualitySearchResult: Sendable {
    public var candidates: [QualityCandidate]
    public var sources: [QualitySourceStatus]
    public init(candidates: [QualityCandidate], sources: [QualitySourceStatus]) { self.candidates = candidates; self.sources = sources }
}

public enum QualityVerdict: Equatable, Sendable { case losslessUpgrade, improved, equivalent, lowerBitrate }
public struct QualityComparison: Equatable, Sendable {
    public let verdict: QualityVerdict
    public let detail: String
    public var label: String {
        switch verdict { case .losslessUpgrade: return "升级（无损）"; case .improved: return "品质提升"; case .equivalent: return "同级 / 不同版本"; case .lowerBitrate: return "码率较低（仅换版本）" }
    }
    public init(original: Track, candidate: QualityCandidate) {
        let metadata = candidate.preview?.metadata
        let codec = (metadata?.sourceCodec ?? metadata?.codec ?? candidate.audioCodec).lowercased()
        let rate = (metadata.map { ($0.sourceBitrate ?? $0.bitrate) / 1000 }) ?? candidate.bitrateKbps
        let oldCodec = (original.metadata.sourceCodec ?? original.metadata.codec ?? original.format).lowercased()
        let oldRate = (original.metadata.sourceBitrate ?? original.metadata.bitrate) / 1000
        let lossless = AudioQuality.isLosslessCodec(codec) && candidate.lossySourceCodec == nil
        if !original.isLossless && lossless {
            verdict = .losslessUpgrade; detail = "候选实际编码为无损；上传前的母带品质仍以试听为准。"
        } else if original.isLossless && !lossless {
            verdict = .lowerBitrate; detail = "原版是无损，候选是有损音频。替换会保留候选编码。"
        } else if original.isLossless && lossless {
            verdict = .equivalent; detail = "两个版本均为无损编码，可比较母带、演唱与混音。"
        } else if rate <= 0 || oldRate <= 0 {
            verdict = .equivalent; detail = "码率信息不完整，请以试听结果为准。"
        } else if codec.contains("opus") && rate >= 150 && oldCodec.contains("mp3") && oldRate <= 192 {
            verdict = .improved; detail = "较高码率 Opus 相对低码率 MP3 通常更有优势；请试听确认。"
        } else if (codec.contains("opus") && rate >= 150 || codec.contains("aac") && rate >= 240 || codec.contains("mp4a") && rate >= 240), oldRate >= 240 {
            verdict = .equivalent; detail = "编码效率不同，不能只用码率数字判断；可按试听选择版本。"
        } else if rate >= oldRate + 32 {
            verdict = .improved; detail = "候选码率高出至少 32 kbps；实际录制与母带质量仍需试听。"
        } else if rate < oldRate - 24 {
            verdict = .lowerBitrate; detail = "候选 \(rate)k，原版 \(oldRate)k。仅在更喜欢这个版本时替换。"
        } else {
            verdict = .equivalent; detail = "音质处于相近档位，可比较不同演唱、混音或母带。"
        }
    }
}
