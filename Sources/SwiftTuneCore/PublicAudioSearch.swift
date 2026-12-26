import Foundation

public enum AsyncDeadline {
    public static func run<T: Sendable>(seconds: TimeInterval, operation: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await operation() }
            group.addTask { try await Task.sleep(for: .seconds(seconds)); throw SwiftTuneError.message("请求超时") }
            defer { group.cancelAll() }
            guard let result = try await group.next() else { throw CancellationError() }; return result
        }
    }
}

public enum QualityRelevance {
    public static func score(_ candidate: QualityCandidate, for original: Track) -> Double {
        let title = TrackMatcher.normalize(original.metadata.title), artist = TrackMatcher.normalizeArtist(original.metadata.artist)
        guard !title.isEmpty || !artist.isEmpty else { return 0.5 }
        let text = candidate.title + " " + candidate.uploader
        let plain = text.replacingOccurrences(of: "[()（）\\[\\]【】]", with: " ", options: .regularExpression)
        let normalized = TrackMatcher.normalize(text) + TrackMatcher.normalize(plain)
        let artistText = TrackMatcher.normalizeArtist(candidate.uploader) + normalized
        let artistScore = !artist.isEmpty && artistText.contains(artist) ? 1.0 : 0.0
        var titleScore = !title.isEmpty && normalized.contains(title) ? 1.0 : 0.0
        if titleScore == 0 {
            let stop: Set<String> = ["the", "and", "a", "official", "audio", "live", "music", "flac", "remix"]
            let tokens = Set(original.metadata.title.components(separatedBy: .alphanumerics.inverted)
                .map(TrackMatcher.normalize).filter { $0.count >= 2 && !stop.contains($0) })
            let overlap = tokens.filter { normalized.contains($0) }.count
            if !tokens.isEmpty, overlap >= min(2, tokens.count) { titleScore = Double(overlap) / Double(tokens.count) * 0.85 }
        }
        return titleScore * 0.75 + artistScore * 0.25
    }
    public static func filter(_ candidates: [QualityCandidate], original: Track) -> [QualityCandidate] {
        candidates.compactMap { item in
            var item = item; item.relevanceScore = score(item, for: original)
            return item.relevanceScore >= 0.24 ? item : nil
        }
    }
}

public struct PublicAudioSearch: Sendable {
    private struct SourceBatch: Sendable {
        let source: AudioCandidateSource
        let candidates: [QualityCandidate]
        let warning: String?
    }
    public typealias Provider = @Sendable (AudioCandidateSource) async throws -> [QualityCandidate]
    public let session: URLSession
    public init(session: URLSession = .shared) { self.session = session }
    public static func isHTTPURL(_ url: URL) -> Bool {
        ["http", "https"].contains(url.scheme?.lowercased() ?? "") && !(url.host ?? "").isEmpty && url.user == nil && url.password == nil
    }
    public static func directInput(_ input: String) -> URL? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.range(of: "^BV[A-Za-z0-9]{10}$", options: .regularExpression) != nil { return URL(string: "https://www.bilibili.com/video/" + value) }
        let text = value.hasPrefix("b23.tv/") ? "https://" + value : value
        guard let url = URL(string: text), isHTTPURL(url) else { return nil }; return url
    }
    public static let directAudioExtensions: Set<String> = ["flac", "wav", "wave", "m4a", "mp3", "aac", "alac", "aiff", "aif", "opus", "ogg", "webm"]
    public static func arguments(source: AudioCandidateSource, query: String) -> [String] {
        ["--ignore-config", "--dump-json", "--flat-playlist", "--no-warnings", "--socket-timeout", "10", "--retries", "0", (source.searchPrefix ?? "") + query]
    }
    public static func decode(_ text: String, source: AudioCandidateSource, query: String, originalDuration: Double) -> [QualityCandidate] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            guard let data = String(line).data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
            let raw = object["webpage_url"] as? String ?? object["url"] as? String ?? object["id"] as? String ?? ""
            let url: URL?
            if source == .youtube, !raw.contains("://") { url = URL(string: "https://www.youtube.com/watch?v=" + raw) }
            else if source == .bilibili, raw.hasPrefix("BV") { url = URL(string: "https://www.bilibili.com/video/" + raw) }
            else { url = URL(string: raw) }
            guard let url, source.accepts(url) else { return nil }
            var row = QualityCandidate(title: object["title"] as? String ?? "公开版本 · \(url.lastPathComponent)",
                uploader: object["uploader"] as? String ?? object["channel"] as? String ?? "", sourceURL: url,
                duration: number(object["duration"]), queryVariant: query, originalDuration: originalDuration, source: source)
            apply(object, to: &row); return row
        }
    }
    public func search(source: AudioCandidateSource, query: String, original: Track, settings: AppSettings) async throws -> [QualityCandidate] {
        if source == .archiveOrg { return try await ArchiveAudioSearch(session: session).search(query: query, original: original) }
        guard source.searchPrefix != nil else { return [] }
        let binary = try BinaryLocator.require("yt-dlp", override: settings.ytDLPPath)
        let dump = try await ProcessRunner.run(executable: binary, arguments: Self.arguments(source: source, query: query), timeout: 13)
        var rows = Array(Self.decode(dump.stdout, source: source, query: query, originalDuration: original.metadata.duration).prefix(source == .youtube ? 8 : 6))
        // YouTube/SoundCloud flat results include titles. Bilibili URL-only entries need a bounded inspection.
        if source == .bilibili {
            let unresolved = Array(rows.filter { $0.title.hasPrefix("公开版本") }.prefix(3))
            let updates = await withTaskGroup(of: QualityCandidate?.self, returning: [UUID: QualityCandidate].self) { group in
                for row in unresolved { group.addTask { try? await inspect(row, settings: settings) } }
                var result: [UUID: QualityCandidate] = [:]
                for await row in group { if let row { result[row.id] = row } }; return result
            }
            rows = rows.map { updates[$0.id] ?? $0 }
        }
        return rows
    }
    public func inspect(_ row: QualityCandidate, settings: AppSettings) async throws -> QualityCandidate {
        guard Self.isHTTPURL(row.sourceURL), row.source.accepts(row.sourceURL) else {
            throw SwiftTuneError.message("音频来源无效")
        }
        let binary = try BinaryLocator.require("yt-dlp", override: settings.ytDLPPath)
        let dump = try await ProcessRunner.run(executable: binary, arguments: Self.inspectionArguments(row.sourceURL), timeout: 13)
        guard let object = try JSONSerialization.jsonObject(with: Data(dump.stdout.utf8)) as? [String: Any] else { throw SwiftTuneError.message("未返回公开音频信息") }
        var result = row
        Self.apply(object, to: &result)
        result.inspection = result.audioCodec.isEmpty && result.bitrateKbps == 0
            ? .unavailable("平台未提供音质") : .complete
        return result
    }
    public func directCandidates(url: URL, original: Track, settings: AppSettings) async throws -> [QualityCandidate] {
        var row = QualityCandidate(title: url.deletingPathExtension().lastPathComponent, uploader: url.host ?? "公开链接", sourceURL: url,
                                   queryVariant: "直接链接", originalDuration: original.metadata.duration, source: .directURL)
        if AudioCandidateSource.classify(url) == .archiveOrg, url.path.hasPrefix("/details/") {
            let id = url.pathComponents.dropFirst(2).first ?? ""
            let data = try await HTTPClient.data(for: HTTPClient.request(ArchiveAudioSearch.metadataURL(id), timeout: 12), session: session)
            let rows = try ArchiveAudioSearch.candidates(data, identifier: id, originalDuration: original.metadata.duration)
            guard !rows.isEmpty else { throw SwiftTuneError.message("该 Archive 项目没有公开 FLAC/WAV 文件。") }
            return Array(rows.prefix(40)).map { item in var item = item; item.queryVariant = "直接链接"; return item }
        }
        if Self.directAudioExtensions.contains(url.pathExtension.lowercased()) {
            row.directAudioURL = url
            var request = HTTPClient.request(url, timeout: 12); request.httpMethod = "HEAD"
            let (_, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse {
                guard (200..<300).contains(http.statusCode) || [405, 501].contains(http.statusCode) else { throw SwiftTuneError.message("公开音频链接不可用（HTTP \(http.statusCode)）。") }
                if http.mimeType == "text/html" {
                    row.directAudioURL = nil
                    return [try await inspect(row, settings: settings)]
                }
                if http.expectedContentLength > 0 { row.fileSizeBytes = http.expectedContentLength }
            }
            return [row]
        }
        row = try await inspect(row, settings: settings)
        return [row]
    }
    public static func aggregate(sources: Set<AudioCandidateSource>, original: Track, excluding: Set<String> = [], timeout: TimeInterval = 15,
                                 provider: @escaping Provider) async throws -> QualitySearchResult {
        let enabled = AudioCandidateSource.searchable.filter { sources.contains($0) }
        guard !enabled.isEmpty else { throw SwiftTuneError.message("请至少选择一个搜索来源，或直接粘贴公开链接。") }
        let batches = await withTaskGroup(of: SourceBatch.self, returning: [SourceBatch].self) { group in
            for source in enabled {
                group.addTask {
                    do { return SourceBatch(source: source, candidates: try await AsyncDeadline.run(seconds: timeout) { try await provider(source) }, warning: nil) }
                    catch { return SourceBatch(source: source, candidates: [], warning: Self.warning(error)) }
                }
            }
            var results: [SourceBatch] = []
            for await result in group { results.append(result) }; return results
        }
        try Task.checkCancellation()
        var seen = excluding, candidates: [QualityCandidate] = [], statuses: [QualitySourceStatus] = []
        for source in enabled {
            guard let batch = batches.first(where: { $0.source == source }) else { continue }
            let relevant = QualityRelevance.filter(batch.candidates, original: original).filter { seen.insert(QualityUpgradeService.sourceKey($0.sourceURL)).inserted }
            candidates += relevant; statuses.append(.init(source: source, count: relevant.count, warning: batch.warning))
        }
        return QualitySearchResult(candidates: QualityUpgradeService.ranked(candidates), sources: statuses)
    }
    static func warning(_ error: Error) -> String {
        let text = error.localizedDescription
        if text.contains("412") || text.contains("429") { return "限流跳过" }
        if text.contains("403") { return "暂不可用" }
        if text.contains("超时") || (error as? URLError)?.code == .timedOut { return "超时跳过" }
        if text.contains("yt-dlp") && text.contains("未找到") { return "未安装 yt-dlp" }
        return "暂不可用"
    }
    static func number(_ value: Any?) -> Double {
        let value = (value as? NSNumber)?.doubleValue ?? (value as? String).flatMap(Double.init) ?? 0
        return value.isFinite && value >= 0 && value < 1e15 ? value : 0
    }
    static func apply(_ object: [String: Any], to row: inout QualityCandidate) {
        if let title = object["title"] as? String, !title.isEmpty { row.title = title }
        row.uploader = object["uploader"] as? String ?? object["channel"] as? String ?? row.uploader
        let duration = number(object["duration"])
        if duration > 0 { row.duration = duration; row.durationDeltaSeconds = row.originalDuration > 0 ? duration - row.originalDuration : 0 }
        func codec(_ entry: [String: Any]) -> String? {
            guard let name = entry["acodec"] as? String, !["", "none", "unknown"].contains(name.lowercased()) else { return nil }
            return name
        }
        let formats = (object["formats"] as? [[String: Any]] ?? []).filter {
            codec($0) != nil && $0["vcodec"] as? String == "none"
        }
        // The selected stream wins over a higher-bitrate alternative.
        let selected = codec(object) != nil ? object : formats.max { number($0["abr"]) < number($1["abr"]) } ?? object
        if let name = codec(selected) { row.audioCodec = name }
        let audioOnly = selected["vcodec"] as? String == "none"
        let size = number(selected["filesize"]) > 0 ? number(selected["filesize"]) : number(selected["filesize_approx"])
        var rate = number(selected["abr"])
        // A combined video format's total bitrate and size do not describe its audio.
        if audioOnly && rate == 0 {
            rate = number(selected["tbr"])
            if rate == 0, size > 0, row.duration > 0 { rate = size * 8 / row.duration / 1000 }
        }
        if rate >= 1, rate < 1_000_000 { row.bitrateKbps = Int(rate) }
        let frequency = number(selected["asr"])
        if frequency > 0 { row.sampleRateHz = Int(frequency) }
        if size > 0 && (audioOnly || selected["vcodec"] == nil) { row.fileSizeBytes = Int64(size) }
    }
}
