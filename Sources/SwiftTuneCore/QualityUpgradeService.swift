import Foundation
import AVFoundation

public enum AudioQualityTier: Int, Comparable, Sendable {
    case standard, high, lossless
    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
    public var label: String { switch self { case .standard: return "标准 / 较低"; case .high: return "高品质"; case .lossless: return "无损" } }
}
public enum AudioQuality {
    public static func isLosslessCodec(_ codec: String) -> Bool {
        let codec = codec.lowercased()
        return ["flac", "alac", "pcm", "wav", "aiff"].contains(codec) || codec.hasPrefix("pcm_")
    }
    public static func tier(codec: String, bitrateKbps: Int) -> AudioQualityTier {
        isLosslessCodec(codec) ? .lossless : (bitrateKbps >= 256 ? .high : .standard)
    }
    public static func summary(_ metadata: AudioMetadata, fallback: String = "待探测") -> String {
        let codec = metadata.sourceCodec ?? metadata.codec ?? fallback
        let bitrate = metadata.sourceBitrate ?? metadata.bitrate
        var parts = [codec.uppercased()]
        if bitrate > 0 { parts.append("\(bitrate / 1000)k") }
        if metadata.sampleRate > 0 { parts.append(String(format: "%.1f kHz", Double(metadata.sampleRate) / 1000)) }
        if metadata.bitDepth > 0 && isLosslessCodec(codec) { parts.append("\(metadata.bitDepth) bit") }
        return parts.joined(separator: " · ")
    }
}
public extension Track {
    var qualityTier: AudioQualityTier { isLossless ? .lossless : AudioQuality.tier(codec: metadata.sourceCodec ?? metadata.codec ?? format, bitrateKbps: (metadata.sourceBitrate ?? metadata.bitrate) / 1000) }
    var isLowQuality: Bool { qualityTier == .standard }
    var qualitySummary: String { AudioQuality.summary(metadata, fallback: format) }
}

public enum QualityCandidateStatus: Equatable, Sendable {
    case candidate, downloading, ready(localURL: URL, probedMetadata: AudioMetadata), skipped, failed(String)
}
public struct QualityCandidate: Identifiable, Equatable, Sendable {
    public var id: UUID = UUID()
    public var title: String
    public var uploader: String
    public var sourceURL: URL
    public var source: AudioCandidateSource
    public var directAudioURL: URL?
    public var lossySourceCodec: String?
    public var relevanceScore: Double = 0
    public var duration: Double
    public var audioCodec: String
    public var bitrateKbps: Int
    public var sampleRateHz: Int
    public var fileSizeBytes: Int64
    public var queryVariant: String
    public var durationDeltaSeconds: Double
    public var originalDuration: Double
    public var downloadedURL: URL?
    public var status: QualityCandidateStatus = .candidate
    public var inspection: AudioInspection = .pending
    public init(title: String, uploader: String = "", sourceURL: URL, duration: Double = 0,
                audioCodec: String = "", bitrateKbps: Int = 0, sampleRateHz: Int = 0, fileSizeBytes: Int64 = 0,
                queryVariant: String = "", originalDuration: Double = 0, source: AudioCandidateSource? = nil) {
        self.title = title; self.uploader = uploader; self.sourceURL = sourceURL; self.duration = duration
        self.source = source ?? AudioCandidateSource.classify(sourceURL)
        self.audioCodec = audioCodec; self.bitrateKbps = bitrateKbps; self.sampleRateHz = sampleRateHz
        self.fileSizeBytes = fileSizeBytes; self.queryVariant = queryVariant
        self.originalDuration = originalDuration
        durationDeltaSeconds = duration > 0 && originalDuration > 0 ? duration - originalDuration : 0
    }
    public var hasSignificantDurationDifference: Bool { duration > 0 && originalDuration > 0 && abs(durationDeltaSeconds) > 30 }
    public var preview: (url: URL, metadata: AudioMetadata)? {
        if case let .ready(url, metadata) = status { return (url, metadata) }; return nil
    }
}

/// All returned URLs are recorded, including skipped rows, so another round never repeats them.
public struct QualitySearchHistory: Sendable {
    public private(set) var seen: Set<String> = []
    public private(set) var round = 0
    public init() {}
    public mutating func nextQuery(for track: Track) -> String {
        defer { round += 1 }; return QualityUpgradeService.query(for: track, round: round)
    }
    public mutating func accept(_ candidates: [QualityCandidate]) -> [QualityCandidate] {
        candidates.filter { seen.insert(QualityUpgradeService.sourceKey($0.sourceURL)).inserted }
    }
}

public struct QualityUpgradeService: Sendable {
    public let paths: AppPaths
    public let session: URLSession
    public init(paths: AppPaths = .init(), session: URLSession = .shared) { self.paths = paths; self.session = session }
    public static func query(for track: Track, round: Int) -> String {
        let suffixes = ["", "official audio", "FLAC", "live", "纯享"]
        return [track.metadata.artist, track.metadata.title, suffixes[max(0, round) % suffixes.count]]
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.joined(separator: " ")
    }
    public static func sourceKey(_ url: URL) -> String {
        if AudioCandidateSource.classify(url) == .youtube {
            let parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
            let id = url.host?.lowercased() == "youtu.be" ? url.lastPathComponent :
                parts?.queryItems?.first { $0.name == "v" }?.value ?? url.lastPathComponent
            return "youtube:" + id
        }
        if let id = BilibiliService.bvid(in: url.path), AudioCandidateSource.classify(url) == .bilibili {
            let page = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "p" }?.value ?? "1"
            return id + ":" + String(max(1, Int(page) ?? 1))
        }
        if AudioCandidateSource.classify(url) == .soundcloud { return "soundcloud:" + url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")) }
        if url.isFileURL { return LibraryFileIdentity.canonical(url).path }
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false); parts?.fragment = nil
        return parts?.url?.absoluteString ?? url.absoluteString
    }
    public static func searchArguments(query: String, source: AudioCandidateSource = .youtube) -> [String] {
        PublicAudioSearch.arguments(source: source, query: query)
    }
    public static func decodeSearch(_ text: String, query: String, originalDuration: Double, source: AudioCandidateSource = .bilibili) -> [QualityCandidate] {
        PublicAudioSearch.decode(text, source: source, query: query, originalDuration: originalDuration)
    }
    public func search(query: String, original: Track, settings: AppSettings, excluding: Set<String> = [],
                       sources: Set<AudioCandidateSource> = AudioCandidateSource.defaults) async throws -> [QualityCandidate] {
        try await searchAll(query: query, original: original, settings: settings, sources: sources, excluding: excluding).candidates
    }
    public func searchAll(query: String, original: Track, settings: AppSettings, sources: Set<AudioCandidateSource> = AudioCandidateSource.defaults,
                          excluding: Set<String> = []) async throws -> QualitySearchResult {
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw SwiftTuneError.message("请输入关键词或公开音频/视频链接。") }
        let client = PublicAudioSearch(session: session)
        if let url = PublicAudioSearch.directInput(query) {
            let found = try await AsyncDeadline.run(seconds: 15) { try await client.directCandidates(url: url, original: original, settings: settings) }
            let rows = found.filter { !excluding.contains(Self.sourceKey($0.sourceURL)) }
            return QualitySearchResult(candidates: Self.ranked(rows), sources: [.init(source: found.first?.source ?? .directURL, count: rows.count)])
        }
        if query.lowercased().hasPrefix("http") || query.hasPrefix("BV") { throw SwiftTuneError.message("链接格式无效，请粘贴完整 HTTP / HTTPS 链接或 BV 号。") }
        return try await PublicAudioSearch.aggregate(sources: sources, original: original, excluding: excluding) { source in
            try await client.search(source: source, query: query, original: original, settings: settings)
        }
    }
    public func workspace(trackID: UUID, sessionID: UUID) -> URL {
        paths.sessionsCache.appendingPathComponent("auditions", isDirectory: true).appendingPathComponent(trackID.uuidString, isDirectory: true).appendingPathComponent(sessionID.uuidString, isDirectory: true)
    }
    public func cleanup(workspace: URL) throws {
        let root = paths.sessionsCache.appendingPathComponent("auditions", isDirectory: true)
        guard LibraryFileIdentity.contains(workspace, in: root), LibraryFileIdentity.canonical(workspace) != LibraryFileIdentity.canonical(root) else {
            throw SwiftTuneError.message("试听缓存路径无效，未删除任何文件。")
        }
        if FileManager.default.fileExists(atPath: workspace.path) { try FileManager.default.removeItem(at: workspace) }
    }
    public func prepare(_ candidate: QualityCandidate, workspace: URL, settings: AppSettings,
                        progress: @escaping @Sendable (String) -> Void = { _ in }) async throws -> QualityCandidate {
        let directory = workspace.appendingPathComponent(candidate.id.uuidString, isDirectory: true)
        let auditions = paths.sessionsCache.appendingPathComponent("auditions", isDirectory: true)
        guard LibraryFileIdentity.contains(workspace, in: auditions), workspace != auditions,
              LibraryFileIdentity.contains(directory, in: workspace) else { throw SwiftTuneError.message("试听缓存目录无效。") }
        // A failed/cancelled probe can be retried without colliding with its old temporary file.
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let source: URL
        if candidate.sourceURL.isFileURL {
            guard LibraryScanner.supportedExtensions.contains(candidate.sourceURL.pathExtension.lowercased()) else { throw SwiftTuneError.message("请选择 FLAC、M4A、MP3、WAV、ALAC、AAC 或 AIFF 音频。") }
            source = directory.appendingPathComponent("source." + candidate.sourceURL.pathExtension.lowercased())
            try Task.checkCancellation()
            try FileManager.default.copyItem(at: candidate.sourceURL, to: source)
        } else if let direct = candidate.directAudioURL {
            guard PublicAudioSearch.isHTTPURL(direct) else { throw SwiftTuneError.message("需要公开 HTTP / HTTPS 音频链接。") }
            progress("下载公开音频原文件…")
            let (temp, response) = try await AsyncDeadline.run(seconds: 240) {
                try await session.download(for: HTTPClient.request(direct, timeout: 120))
            }
            defer { try? FileManager.default.removeItem(at: temp) }
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                throw SwiftTuneError.message("公开音频下载失败（HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)）")
            }
            let ext = direct.pathExtension.lowercased()
            source = directory.appendingPathComponent("source." + (ext == "wave" ? "wav" : ext))
            try FileManager.default.moveItem(at: temp, to: source)
        } else {
            guard PublicAudioSearch.isHTTPURL(candidate.sourceURL) else { throw SwiftTuneError.message("仅支持公开 HTTP / HTTPS 链接或本地音频。") }
            let binary = try BinaryLocator.require("yt-dlp", override: settings.ytDLPPath)
            let dump: ProcessResult
            do { dump = try await ProcessRunner.run(executable: binary, arguments: ["--ignore-config", "--no-playlist", "--no-warnings", "--newline", "--progress", "--socket-timeout", "15", "--retries", "1", "-f", "bestaudio/best", "--print", "after_move:filepath", "-o", directory.appendingPathComponent("source.%(ext)s").path, candidate.sourceURL.absoluteString], timeout: 240, progress: progress) }
            catch is CancellationError { throw CancellationError() }
            catch { throw Self.publicMediaError(error, source: candidate.source) }
            guard let path = dump.stdout.split(whereSeparator: \.isNewline).last.map(String.init) else { throw SwiftTuneError.message("下载未返回音频路径。") }
            source = URL(fileURLWithPath: path)
            guard LibraryFileIdentity.contains(source, in: directory), FileManager.default.fileExists(atPath: source.path) else { throw SwiftTuneError.message("未找到试听音频。") }
        }
        try Task.checkCancellation()
        progress("探测真实编码与音质")
        var probed = try await probe(source, workspace: directory, settings: settings)
        var playback = source
        if !Self.canPlayNatively(source) {
            // ALAC preserves the decoded stream without introducing a second lossy encoding.
            playback = directory.appendingPathComponent("preview.m4a")
            let ffmpeg = try BinaryLocator.require("ffmpeg", override: settings.ffmpegPath)
            _ = try await ProcessRunner.run(executable: ffmpeg, arguments: ["-hide_banner", "-nostdin", "-y", "-i", source.path, "-map", "0:a:0", "-vn", "-c:a", "alac", playback.path], timeout: 120)
            guard Self.canPlayNatively(playback) else { throw SwiftTuneError.message("该音频无法用于原生试听。") }
        }
        let real = probed.metadata
        // The ready metadata describes the source, even if a native playback container was needed.
        probed.url = playback
        var result = candidate
        result.duration = real.duration; result.audioCodec = real.codec ?? candidate.audioCodec
        result.bitrateKbps = real.bitrate / 1000; result.sampleRateHz = real.sampleRate; result.fileSizeBytes = probed.fileSize
        if candidate.originalDuration > 0 { result.durationDeltaSeconds = real.duration - candidate.originalDuration }
        result.downloadedURL = source
        result.status = .ready(localURL: playback, probedMetadata: real)
        return result
    }
    public func probe(_ url: URL, workspace: URL, settings: AppSettings) async throws -> Track {
        let reader = AudioMetadataReader(paths: AppPaths(root: workspace.appendingPathComponent("metadata", isDirectory: true)))
        var track = try await reader.read(url)
        let ffmpeg = BinaryLocator.locate("ffmpeg", override: settings.ffmpegPath)
        let sibling = ffmpeg?.deletingLastPathComponent().appendingPathComponent("ffprobe")
        let ffprobe = sibling.flatMap { FileManager.default.isExecutableFile(atPath: $0.path) ? $0 : nil } ?? BinaryLocator.locate("ffprobe")
        if let ffprobe {
            let dump = try await ProcessRunner.run(executable: ffprobe, arguments: ["-v", "error", "-select_streams", "a:0", "-show_entries", "stream=codec_name,sample_rate,bits_per_raw_sample,bits_per_sample,bit_rate,channels,duration:format=duration,bit_rate", "-of", "json", url.path], timeout: 20)
            if let object = try JSONSerialization.jsonObject(with: Data(dump.stdout.utf8)) as? [String: Any],
               let stream = (object["streams"] as? [[String: Any]])?.first {
                let format = object["format"] as? [String: Any] ?? [:]
                track.metadata.codec = (stream["codec_name"] as? String)?.uppercased() ?? track.metadata.codec
                track.metadata.sampleRate = Int(Self.number(stream["sample_rate"]))
                track.metadata.channels = Int(Self.number(stream["channels"]))
                track.metadata.bitDepth = Int(max(Self.number(stream["bits_per_raw_sample"]), Self.number(stream["bits_per_sample"])))
                let duration = Self.number(stream["duration"]) > 0 ? Self.number(stream["duration"]) : Self.number(format["duration"])
                if duration > 0 { track.metadata.duration = duration }
                let bitrate = Self.number(stream["bit_rate"])
                if bitrate > 0 { track.metadata.bitrate = Int(bitrate) }
            }
        }
        guard track.metadata.duration > 0, track.metadata.sampleRate > 0, track.metadata.codec != nil else { throw SwiftTuneError.message("无法读取候选音频的真实格式。请检查文件或安装 ffmpeg。") }
        return track
    }
    private static func number(_ value: Any?) -> Double {
        let value = (value as? NSNumber)?.doubleValue ?? (value as? String).flatMap(Double.init) ?? 0
        return value.isFinite && value >= 0 && value < 1e15 ? value : 0
    }
    static func publicMediaError(_ error: Error, source: AudioCandidateSource = .bilibili) -> SwiftTuneError {
        let text = error.localizedDescription
        for status in [412, 403, 429] where text.contains("HTTP Error \(status)") || text.contains("HTTP \(status)") {
            return .message("\(source.label) 暂时拒绝公开音频请求（HTTP \(status)）。请稍后重试、选择其他来源，或导入本地音频对比。")
        }
        return .message(text)
    }
    private static func canPlayNatively(_ url: URL) -> Bool {
        guard let player = try? MislabeledAudio.player(for: url) else { return false }
        return player.duration > 0 && player.prepareToPlay()
    }
}
