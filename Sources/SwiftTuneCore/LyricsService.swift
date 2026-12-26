import Foundation

public struct LyricsResult: Sendable {
    public var text: String
    public var lines: [LyricLine]
    public var source: String
}
public struct LyricsService {
    public let paths: AppPaths
    public let session: URLSession
    public init(paths: AppPaths = .init(), session: URLSession = .shared) { self.paths = paths; self.session = session }
    public func local(for track: Track) -> LyricsResult? {
        let sidecar = track.url.deletingPathExtension().appendingPathExtension("lrc")
        let legacySidecar = URL(fileURLWithPath: track.url.path + ".lrc")
        let cached = paths.lyrics.appendingPathComponent(track.id.uuidString + ".lrc")
        for (url, source) in [(sidecar, "本地 LRC"), (legacySidecar, "本地 LRC")] {
            if let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) {
                return LyricsResult(text: text, lines: LRCParser.parse(text), source: source)
            }
        }
        if let text = track.metadata.embeddedLyrics, !text.isEmpty { return LyricsResult(text: text, lines: LRCParser.parse(text), source: "内嵌歌词") }
        if let data = try? Data(contentsOf: cached), let text = String(data: data, encoding: .utf8) {
            return LyricsResult(text: text, lines: LRCParser.parse(text), source: "LRCLIB 缓存")
        }
        return nil
    }
    public func fetch(for track: Track) async throws -> LyricsResult {
        struct Response: Decodable { var trackName: String?; var artistName: String?; var duration: Double?; var syncedLyrics: String?; var plainLyrics: String?; var instrumental: Bool? }
        var components = URLComponents(string: "https://lrclib.net/api/get")!
        components.queryItems = [URLQueryItem(name: "track_name", value: track.metadata.title), URLQueryItem(name: "artist_name", value: track.metadata.artist)]
        if !track.metadata.album.isEmpty { components.queryItems?.append(URLQueryItem(name: "album_name", value: track.metadata.album)) }
        if track.metadata.duration > 0 { components.queryItems?.append(URLQueryItem(name: "duration", value: String(Int(track.metadata.duration)))) }
        var result: Response?
        if let url = components.url, let data = try? await HTTPClient.data(for: HTTPClient.request(url), session: session) { result = try? JSONDecoder().decode(Response.self, from: data) }
        if result?.syncedLyrics == nil {
            components = URLComponents(string: "https://lrclib.net/api/search")!
            components.queryItems = [URLQueryItem(name: "track_name", value: track.metadata.title), URLQueryItem(name: "artist_name", value: track.metadata.artist)]
            let data = try await HTTPClient.data(for: HTTPClient.request(components.url!), session: session)
            let matches = try JSONDecoder().decode([Response].self, from: data).filter {
                TrackMatcher.similarity(TrackMatcher.normalize($0.trackName ?? ""), TrackMatcher.normalize(track.metadata.title)) >= 0.8 &&
                (track.metadata.artist.isEmpty || TrackMatcher.similarity(TrackMatcher.normalizeArtist($0.artistName ?? ""), TrackMatcher.normalizeArtist(track.metadata.artist)) >= 0.65) &&
                (track.metadata.duration <= 0 || abs(($0.duration ?? track.metadata.duration) - track.metadata.duration) < 12)
            }.sorted { abs(($0.duration ?? 0) - track.metadata.duration) < abs(($1.duration ?? 0) - track.metadata.duration) }
            result = matches.first(where: { $0.syncedLyrics != nil }) ?? matches.first ?? result
        }
        try Task.checkCancellation()
        guard let result, let text = result.syncedLyrics ?? result.plainLyrics, !text.isEmpty else {
            throw SwiftTuneError.message(result?.instrumental == true ? "LRCLIB 标记为纯音乐。" : "LRCLIB 暂无匹配歌词。")
        }
        try paths.prepare()
        let cache = paths.lyrics.appendingPathComponent(track.id.uuidString + ".lrc")
        try Data(text.utf8).write(to: cache, options: .atomic)
        return LyricsResult(text: text, lines: LRCParser.parse(text), source: "LRCLIB")
    }
    public func exportSidecar(_ result: LyricsResult, for track: Track) throws {
        try Data(result.text.utf8).write(to: track.url.deletingPathExtension().appendingPathExtension("lrc"), options: .atomic)
    }
}
