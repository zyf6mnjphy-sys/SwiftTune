import Foundation

public enum HTTPClient {
    public static func data(for request: URLRequest, session: URLSession = .shared) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw SwiftTuneError.message("网络请求失败（HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)）")
        }
        return data
    }
    public static func request(_ url: URL, timeout: Double = 25) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setValue("SwiftTune/1.0 (personal desktop music player)", forHTTPHeaderField: "User-Agent")
        return request
    }
}

public struct BilibiliService {
    public var ytDLPOverride: String
    public init(ytDLPOverride: String = "") { self.ytDLPOverride = ytDLPOverride }
    public static func bvid(in text: String) -> String? {
        guard let range = text.range(of: "BV[A-Za-z0-9]{10}", options: .regularExpression) else { return nil }
        return String(text[range])
    }
    public static func isPublicBilibiliURL(_ url: URL) -> Bool {
        guard ["https", "http"].contains(url.scheme?.lowercased() ?? ""), let host = url.host?.lowercased(),
              url.user == nil, url.password == nil, url.port == nil || url.port == 443 || url.port == 80 else { return false }
        return host == "bilibili.com" || host.hasSuffix(".bilibili.com") || host == "b23.tv" || host == "www.b23.tv"
    }
    public static func secureArtworkURL(_ string: String?) -> URL? {
        guard let string, var parts = URLComponents(string: string.hasPrefix("//") ? "https:" + string : string) else { return nil }
        if parts.scheme == "http" { parts.scheme = "https" }
        guard parts.scheme == "https", parts.host != nil else { return nil }
        return parts.url
    }
    public func resolve(_ text: String) async throws -> URL {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("BV"), let id = Self.bvid(in: text) { return URL(string: "https://www.bilibili.com/video/\(id)")! }
        let input = text.hasPrefix("b23.tv/") ? "https://" + text : text
        guard let inputURL = URL(string: input), Self.isPublicBilibiliURL(inputURL),
              var parts = URLComponents(url: inputURL, resolvingAgainstBaseURL: false) else {
            throw SwiftTuneError.message("请输入 B 站视频链接、BV 号或 b23.tv 短链；歌单文字请切换到纯文本模式。")
        }
        parts.scheme = "https"
        guard let url = parts.url else { throw SwiftTuneError.message("无效 B 站地址") }
        if url.host?.hasSuffix("b23.tv") == true {
            var request = HTTPClient.request(url); request.httpMethod = "GET"
            let (_, response) = try await URLSession.shared.data(for: request)
            guard let resolved = response.url, Self.isPublicBilibiliURL(resolved), Self.bvid(in: resolved.path) != nil else {
                throw SwiftTuneError.message("短链没有跳转到公开 B 站视频。")
            }
            return resolved
        }
        guard Self.bvid(in: url.path) != nil else { throw SwiftTuneError.message("链接中没有找到 BV 号。") }
        return url
    }
    public func fetch(_ text: String) async throws -> VideoInfo {
        let url = try await resolve(text)
        guard let id = Self.bvid(in: url.path) else { throw SwiftTuneError.message("无效 BV 号") }
        do {
            let api = URL(string: "https://api.bilibili.com/x/web-interface/view?bvid=\(id)")!
            var request = HTTPClient.request(api)
            request.setValue("https://www.bilibili.com", forHTTPHeaderField: "Referer")
            let data = try await HTTPClient.data(for: request)
            let info = try Self.decodeWebAPI(data, sourceURL: url)
            // yt-dlp also exposes public chapters; public API remains sufficient if it is unavailable.
            if let binary = BinaryLocator.locate("yt-dlp", override: ytDLPOverride) {
                if let dump = try? await ProcessRunner.run(executable: binary, arguments: ["--ignore-config", "--dump-single-json", "--skip-download", "--no-playlist", "--socket-timeout", "15", "--retries", "1", url.absoluteString]),
                   let enhanced = try? Self.decodeYTDLP(Data(dump.stdout.utf8), sourceURL: url) {
                    var result = info
                    if !enhanced.chapters.isEmpty { result.chapters = enhanced.chapters }
                    if !enhanced.tags.isEmpty { result.tags = enhanced.tags }
                    return result
                }
            }
            try Task.checkCancellation()
            return info
        } catch is CancellationError { throw CancellationError() }
        catch {
            let binary = try BinaryLocator.require("yt-dlp", override: ytDLPOverride)
            let dump = try await ProcessRunner.run(executable: binary, arguments: ["--ignore-config", "--dump-single-json", "--no-playlist", "--socket-timeout", "20", "--retries", "1", url.absoluteString])
            return try Self.decodeYTDLP(Data(dump.stdout.utf8), sourceURL: url)
        }
    }
    public static func decodeWebAPI(_ data: Data, sourceURL: URL) throws -> VideoInfo {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any], (root["code"] as? Int) == 0,
              let value = root["data"] as? [String: Any], let title = value["title"] as? String else {
            throw SwiftTuneError.message("B 站接口未返回公开视频信息。")
        }
        let owner = value["owner"] as? [String: Any]
        let pages = (value["pages"] as? [[String: Any]] ?? []).enumerated().map {
            VideoPage(title: $0.element["part"] as? String ?? "P\($0.offset + 1)", duration: ($0.element["duration"] as? NSNumber)?.doubleValue ?? 0,
                      index: $0.element["page"] as? Int ?? $0.offset + 1)
        }
        let selectedPage = URLComponents(url: sourceURL, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "p" })?.value.flatMap(Int.init)
        let page = selectedPage.flatMap { p in pages.first { $0.index == p } }
        return VideoInfo(title: page?.title ?? title, uploader: owner?["name"] as? String ?? "",
                         duration: page?.duration ?? (value["duration"] as? NSNumber)?.doubleValue ?? 0,
                         thumbnail: secureArtworkURL(value["pic"] as? String), description: value["desc"] as? String ?? "",
                         pages: selectedPage == nil ? pages : [], sourceURL: sourceURL)
    }
    public static func decodeYTDLP(_ data: Data, sourceURL: URL? = nil) throws -> VideoInfo {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw SwiftTuneError.message("视频信息 JSON 无效") }
        let value = (root["entries"] as? [[String: Any]])?.first ?? root
        let chapters = (value["chapters"] as? [[String: Any]] ?? []).compactMap { c -> VideoChapter? in
            guard let start = (c["start_time"] as? NSNumber)?.doubleValue, start >= 0 else { return nil }
            return VideoChapter(title: c["title"] as? String ?? "", start: start, end: (c["end_time"] as? NSNumber)?.doubleValue)
        }
        let entries = root["entries"] as? [[String: Any]] ?? []
        let pages = entries.count > 1 ? entries.enumerated().map { VideoPage(title: $0.element["title"] as? String ?? "", duration: ($0.element["duration"] as? NSNumber)?.doubleValue ?? 0, index: $0.offset + 1) } : []
        return VideoInfo(title: value["title"] as? String ?? "B 站歌单", uploader: value["uploader"] as? String ?? "",
                         duration: (value["duration"] as? NSNumber)?.doubleValue ?? 0,
                         thumbnail: secureArtworkURL(value["thumbnail"] as? String),
                         description: value["description"] as? String ?? "", chapters: chapters, pages: pages,
                         tags: value["tags"] as? [String] ?? [], sourceURL: sourceURL ?? (value["webpage_url"] as? String).flatMap(URL.init(string:)))
    }
    public func search(artist: String, title: String) async throws -> VideoInfo {
        let binary = try BinaryLocator.require("yt-dlp", override: ytDLPOverride)
        let result = try await ProcessRunner.run(executable: binary, arguments: ["--ignore-config", "--dump-single-json", "--skip-download", "--socket-timeout", "20", "--retries", "1", "bilisearch1:\(artist) \(title)"])
        let info = try Self.decodeYTDLP(Data(result.stdout.utf8))
        guard let url = info.sourceURL, Self.isPublicBilibiliURL(url) else { throw SwiftTuneError.message("没有找到可预览的公开 B 站视频。") }
        return info
    }
}
