import XCTest
@testable import SwiftTuneCore

private func requestBody(_ request: URLRequest) -> Data {
    if let data = request.httpBody { return data }
    guard let stream = request.httpBodyStream else { return Data() }
    stream.open(); defer { stream.close() }
    var data = Data(), buffer = [UInt8](repeating: 0, count: 4096)
    while stream.hasBytesAvailable {
        let count = stream.read(&buffer, maxLength: buffer.count)
        guard count > 0 else { break }; data.append(contentsOf: buffer.prefix(count))
    }
    return data
}

private final class ConnectionProbeProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url else { return }
        let host = url.host ?? ""
        if host.hasPrefix("network-error") || host.hasPrefix("cancelled") {
            let code: URLError.Code = host.hasPrefix("cancelled") ? .cancelled : .cannotConnectToHost
            client?.urlProtocol(self, didFailWithError: NSError(domain: NSURLErrorDomain, code: code.rawValue,
                userInfo: [NSLocalizedDescriptionKey: "Untrusted diagnostic with synthetic-test-token"]))
            return
        }
        var code = 400, body = Data(#"{"error":{"message":"Do not echo synthetic-test-token"}}"#.utf8)
        if request.value(forHTTPHeaderField: "Authorization") != "Bearer synthetic-test-token" { code = 401 }
        else if url.path == "/v1/models" && request.httpMethod == "GET" {
            if host.hasPrefix("fallback404") { code = 404 }
            else if host.hasPrefix("fallback405") || host.hasPrefix("legacy") { code = 405 }
            else if host.hasPrefix("restricted") { code = 403 }
            else if host.hasPrefix("limited") { code = 429 }
            else if host.hasPrefix("bad-payload") { code = 200; body = Data("<html>Not an API</html>".utf8) }
            else { code = 200; body = Data(#"{"object":"list","data":[{"id":"gpt-4o-mini"}]}"#.utf8) }
        } else if url.path == "/v1/chat/completions" && request.httpMethod == "POST" && !host.hasPrefix("models-only"),
                  request.value(forHTTPHeaderField: "Content-Type") == "application/json",
                  let json = try? JSONSerialization.jsonObject(with: requestBody(request)) as? [String: Any],
                  json["model"] as? String == "gpt-4o-mini", let messages = json["messages"] as? [[String: String]],
                  messages.count == 1, messages[0]["role"] == "user", messages[0]["content"] == "Hi" {
            if host.hasPrefix("legacy") && json["max_completion_tokens"] != nil { code = host.hasPrefix("legacy422") ? 422 : 400 }
            else if (json["max_tokens"] as? Int == 1 || json["max_completion_tokens"] as? Int == 1) {
                code = 200; body = Data(#"{"choices":[{"message":{"content":""},"finish_reason":"length"}]}"#.utf8)
            }
        }
        let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body); client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

private final class StubServiceProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url else { return }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
        var code = 200, body = Data()
        if url.path == "/chat/completions" {
            if request.value(forHTTPHeaderField: "Authorization") != "Bearer synthetic-test-token" { code = 401 }
            else if let json = try? JSONSerialization.jsonObject(with: requestBody(request)) as? [String: Any],
                    (json["response_format"] as? [String: String])?["type"] == "json_object", (json["messages"] as? [[String: String]])?.count == 2 {
                if json["model"] as? String == "simulate-error" { code = 503 }
                else {
                    let content = #"{"tracks":[{"title":"晴天","artist":"周杰伦","year":2003,"startSeconds":999,"endSeconds":1000}]}"#
                    body = try! JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": content]]]])
                }
            } else { code = 400 }
        } else if url.host == "itunes.apple.com" {
            if value("country") == "CN" { body = Data(#"{"results":[]}"#.utf8) }
            else {
                body = Data(#"{"results":[{"trackName":"晴天","artistName":"错误歌手","collectionName":"错误专辑"},{"trackName":"晴天","artistName":"周杰伦","collectionName":"叶惠美","releaseDate":"2003-07-31","primaryGenreName":"Mandopop","artworkUrl100":"https://art.example.invalid/100x100bb.jpg","trackViewUrl":"https://music.apple.com/test"}]}"#.utf8)
            }
        } else if url.host == "art.example.invalid" {
            if url.path.contains("600x600bb") { body = Data([137, 80, 78, 71]) } else { code = 400 }
        } else if url.path == "/api/get" {
            if value("track_name") == "Exact" {
                body = Data(#"{"trackName":"Exact","artistName":"Artist","duration":100,"syncedLyrics":"[00:02.00]Exact line"}"#.utf8)
            } else { code = 404 }
        } else if url.path == "/api/search" {
            body = Data(#"[{"trackName":"晴天","artistName":"错误歌手","duration":100,"syncedLyrics":"[00:01]wrong"},{"trackName":"晴天","artistName":"周杰伦","duration":200,"syncedLyrics":"[00:01]wrong duration"},{"trackName":"晴天","artistName":"周杰伦","duration":101,"syncedLyrics":"[00:03]正确匹配"}]"#.utf8)
        } else { code = 404 }
        let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body); client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class PublicServiceTests: XCTestCase {
    func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [StubServiceProtocol.self]
        return URLSession(configuration: config)
    }
    func testITunesRegionFallbackAndConfidentMatch() async throws {
        let dir = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: dir) }
        let service = MetadataEnricher(paths: .init(root: dir), session: session())
        let result = try await service.enrich(Fixtures.track("晴天"))
        XCTAssertEqual(result.metadata.album, "叶惠美"); XCTAssertEqual(result.metadata.year, 2003)
        XCTAssertEqual(result.metadata.genre, "Mandopop"); XCTAssertEqual(result.metadata.storeURL?.host, "music.apple.com")
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(result.metadata.artworkPath)))
    }
    func testEnrichmentPreservesExistingMetadata() async throws {
        let dir = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: dir) }
        var track = Fixtures.track("晴天"); track.metadata.album = "本地专辑"; track.metadata.year = 1992; track.metadata.genre = "本地分类"
        let result = try await MetadataEnricher(paths: .init(root: dir), session: session()).enrich(track)
        XCTAssertEqual(result.metadata.album, "本地专辑"); XCTAssertEqual(result.metadata.year, 1992); XCTAssertEqual(result.metadata.genre, "本地分类")
    }
    func testLyricsExactGetAndCache() async throws {
        let dir = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: dir) }
        let track = Fixtures.track("Exact", artist: "Artist"), service = LyricsService(paths: .init(root: dir), session: session())
        let result = try await service.fetch(for: track)
        XCTAssertEqual(result.lines.first?.time, 2); XCTAssertEqual(service.local(for: track)?.source, "LRCLIB 缓存")
    }
    func testLyricsSearchRejectsWrongArtistAndDuration() async throws {
        let dir = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: dir) }
        let result = try await LyricsService(paths: .init(root: dir), session: session()).fetch(for: Fixtures.track("晴天"))
        XCTAssertEqual(result.lines.first?.text, "正确匹配")
    }
    func testAIRequestStrictJSONAndDeterministicMerge() async throws {
        var settings = AppSettings(); settings.aiEnabled = true; settings.apiBaseURL = "https://api.example.invalid"
        let expected = [ImportTrack(title: "晴天", artist: "周杰伦", startSeconds: 0, endSeconds: 100)]
        let result = try await AITracklistClient(settings: settings, apiKey: "synthetic-test-token", session: session())
            .enhance(video: .init(title: "1992有哪些好歌", duration: 100), pastedComments: "测试", deterministic: expected)
        XCTAssertEqual(result[0].year, 2003); XCTAssertEqual(result[0].startSeconds, 0); XCTAssertEqual(result[0].endSeconds, 100)
    }
    func testAIDisabledDoesNotNeedNetworkOrKey() async throws {
        let expected = [ImportTrack(title: "晴天")]
        let result = try await AITracklistClient(settings: .init(), apiKey: "", session: session()).enhance(video: .init(title: "a"), pastedComments: "", deterministic: expected)
        XCTAssertEqual(result, expected)
    }
    func testAIHTTPErrorIsExposedForGracefulCallerFallback() async {
        var settings = AppSettings(); settings.aiEnabled = true; settings.model = "simulate-error"; settings.apiBaseURL = "https://api.example.invalid"
        do {
            _ = try await AITracklistClient(settings: settings, apiKey: "synthetic-test-token", session: session()).enhance(video: .init(title: "a"), pastedComments: "", deterministic: [])
            XCTFail("Expected caller-visible API failure")
        } catch { XCTAssertTrue(error.localizedDescription.contains("503")) }
    }
    func connectionClient(host: String = "models-only.example.invalid", key: String = "synthetic-test-token") -> AITracklistClient {
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [ConnectionProbeProtocol.self]
        var settings = AppSettings(); settings.apiBaseURL = "https://\(host)/v1/"
        return AITracklistClient(settings: settings, apiKey: key, session: URLSession(configuration: config))
    }
    func testConnectionValidatesWithModelsWithoutGeneration() async throws {
        let result = try await connectionClient(key: "  synthetic-test-token\n").testConnection()
        XCTAssertEqual(result, "连接成功，API Key 已验证")
    }
    func testConnectionInvalidKey401DoesNotEchoKey() async {
        do {
            _ = try await connectionClient(key: "invalid-test-key").testConnection(); XCTFail("Expected authentication failure")
        } catch {
            XCTAssertEqual(error.localizedDescription, "API Key 无效（HTTP 401）")
            XCTAssertFalse(error.localizedDescription.contains("invalid-test-key"))
            XCTAssertFalse(error.localizedDescription.contains("synthetic-test-token"))
        }
    }
    func testConnectionRejectsInvalidBaseURLs() async {
        for base in ["not a url", "https://", "ftp://example.com", "https://bad host/v1", "https://user:password@example.com/v1", "https://example.com/v1?key=secret"] {
            var client = connectionClient(); client.settings.apiBaseURL = base
            do { _ = try await client.testConnection(); XCTFail("Expected invalid base URL") }
            catch { XCTAssertTrue(error.localizedDescription.contains("API Base URL 无效")); XCTAssertFalse(error.localizedDescription.contains("password")) }
        }
    }
    func testConnectionRequiresKey() async {
        do { _ = try await connectionClient(key: " \n ").testConnection(); XCTFail("Expected empty-key validation") }
        catch { XCTAssertEqual(error.localizedDescription, "请先粘贴 API Key。") }
    }
    func testConnectionFallsBackWhenModelsUnavailable() async throws {
        for host in ["fallback404.example.invalid", "fallback405.example.invalid", "restricted.example.invalid"] {
            let result = try await connectionClient(host: host).testConnection()
            XCTAssertEqual(result, "连接成功，模型可用")
        }
    }
    func testConnectionRetriesLegacyTokenParameter() async throws {
        for host in ["legacy400.example.invalid", "legacy422.example.invalid"] {
            let result = try await connectionClient(host: host).testConnection()
            XCTAssertEqual(result, "连接成功，模型可用")
        }
    }
    func testConnectionReportsRateLimit() async {
        do { _ = try await connectionClient(host: "limited.example.invalid").testConnection(); XCTFail("Expected rate limit") }
        catch { XCTAssertTrue(error.localizedDescription.contains("额度不足")); XCTAssertTrue(error.localizedDescription.contains("HTTP 429")) }
    }
    func testConnectionDoesNotExposeNetworkErrorDetails() async {
        do { _ = try await connectionClient(host: "network-error.example.invalid").testConnection(); XCTFail("Expected network failure") }
        catch { XCTAssertTrue(error.localizedDescription.contains("无法连接 API")); XCTAssertFalse(error.localizedDescription.contains("synthetic-test-token")) }
    }
    func testConnectionRejectsUnexpectedPayload() async {
        do { _ = try await connectionClient(host: "bad-payload.example.invalid").testConnection(); XCTFail("Expected non-API response rejection") }
        catch { XCTAssertTrue(error.localizedDescription.contains("返回格式不兼容")) }
    }
    func testConnectionPreservesCancellation() async {
        do { _ = try await connectionClient(host: "cancelled.example.invalid").testConnection(); XCTFail("Expected cancellation") }
        catch { XCTAssertTrue(error is CancellationError) }
    }
}
