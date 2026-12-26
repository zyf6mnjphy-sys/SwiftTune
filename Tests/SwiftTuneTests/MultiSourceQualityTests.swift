import XCTest
@testable import SwiftTuneCore

private final class ArchiveStub: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        var body = request.url!.path.contains("advancedsearch") ? #"{"response":{"docs":[{"identifier":"public-test"}]}}"# :
            #"{"metadata":{"title":"测试音乐","creator":"陈一发儿"},"files":[{"name":"01 阿婆说.flac","title":"阿婆说","source":"original","length":"4:07","size":"1234567"}]}"#
        if request.url!.path == "/metadata/album" { body = #"{"metadata":{"title":"公开专辑","creator":"测试歌手"},"files":[{"name":"first.flac"},{"name":"second.wav"}]}"# }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8)); client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
private actor SearchBarrier {
    var waits: [CheckedContinuation<Void, Never>] = []
    func arrive() async {
        await withCheckedContinuation { continuation in
            waits.append(continuation)
            if waits.count == 3 { let all = waits; waits = []; all.forEach { $0.resume() } }
        }
    }
}
final class MultiSourceQualityTests: XCTestCase {
    var original: Track { var track = Fixtures.track("阿婆说", artist: "陈一发儿", ext: "mp3", duration: 246); track.metadata.codec = "MP3"; track.metadata.bitrate = 324000; return track }
    func row(_ source: AudioCandidateSource = .youtube, title: String = "陈一发儿 - 阿婆说", codec: String = "AAC", rate: Int = 256, duration: Double = 247) -> QualityCandidate {
        let urls: [AudioCandidateSource: String] = [.youtube: "https://www.youtube.com/watch?v=abcdefghijk", .archiveOrg: "https://archive.org/download/public-test/song.flac", .soundcloud: "https://soundcloud.com/test/song", .bilibili: "https://www.bilibili.com/video/BV1234567890"]
        return QualityCandidate(title: title, uploader: "陈一发儿", sourceURL: URL(string: urls[source] ?? "https://example.test/song.flac")!, duration: duration, audioCodec: codec, bitrateKbps: rate, originalDuration: 246, source: source)
    }
    func session() -> URLSession { let c = URLSessionConfiguration.ephemeral; c.protocolClasses = [ArchiveStub.self]; return URLSession(configuration: c) }
    func testSourcesRoundTripAndDefaultsIncludeIndependentPublicProviders() throws {
        let data = try JSONEncoder().encode(AudioCandidateSource.allCases)
        XCTAssertEqual(try JSONDecoder().decode([AudioCandidateSource].self, from: data), AudioCandidateSource.allCases)
        XCTAssertTrue(AudioCandidateSource.defaults.isSuperset(of: [.youtube, .archiveOrg, .soundcloud]))
        XCTAssertFalse(AudioCandidateSource.defaults.contains(.directURL)); XCTAssertFalse(AudioCandidateSource.defaults.contains(.localFile))
        XCTAssertEqual(PublicAudioSearch.arguments(source: .youtube, query: "陈一发儿 阿婆说").last, "ytsearch8:陈一发儿 阿婆说")
        XCTAssertEqual(PublicAudioSearch.arguments(source: .soundcloud, query: "song").last, "scsearch6:song")
        XCTAssertEqual(PublicAudioSearch.arguments(source: .bilibili, query: "song").last, "bilisearch6:song")
    }
    func testCleanDefaultAndFiveDistinctQueryRounds() {
        let queries = (0..<5).map { QualityUpgradeService.query(for: original, round: $0) }
        XCTAssertEqual(queries[0], "陈一发儿 阿婆说"); XCTAssertEqual(queries[1], "陈一发儿 阿婆说 official audio")
        XCTAssertTrue(queries[2].hasSuffix("FLAC")); XCTAssertTrue(queries[3].hasSuffix("live")); XCTAssertTrue(queries[4].hasSuffix("纯享"))
        XCTAssertEqual(Set(queries).count, 5)
    }
    func testDirectURLAndBVDetectionAcrossProviders() throws {
        for text in ["https://youtu.be/abcdefghijk", "https://soundcloud.com/test/song", "https://bandcamp.example/track/song", "https://archive.org/download/item/track.flac", "http://audio.example/song.wav?download=1", "BV1234567890", "b23.tv/abc"] {
            XCTAssertNotNil(PublicAudioSearch.directInput(text), text)
        }
        for text in ["陈一发儿 阿婆说", "file:///etc/passwd", "ftp://example.org/song", "https://user:pass@example.com/song", "https:// bad"] { XCTAssertNil(PublicAudioSearch.directInput(text), text) }
        XCTAssertEqual(PublicAudioSearch.directInput("BV1234567890")?.absoluteString, "https://www.bilibili.com/video/BV1234567890")
    }
    func testYouTubeURLFormsDeduplicateAcrossSeenHistory() {
        var a = row(), b = a
        b.sourceURL = URL(string: "https://youtu.be/abcdefghijk?si=tracking")!
        a.sourceURL = URL(string: "https://www.youtube.com/watch?v=abcdefghijk&utm_source=test")!
        var history = QualitySearchHistory(); XCTAssertEqual(history.accept([a, b]).count, 1)
        b.status = .skipped; XCTAssertTrue(history.accept([b]).isEmpty)
    }
    func testFlatYouTubeAndSoundCloudJSONOnlyAcceptCorrectHosts() {
        let yt = #"{"id":"abcdefghijk","title":"陈一发儿 阿婆说","channel":"音乐","duration":247}"#
        let rows = PublicAudioSearch.decode(yt, source: .youtube, query: "clean", originalDuration: 246)
        XCTAssertEqual(rows.count, 1); XCTAssertEqual(rows.first?.source, .youtube); XCTAssertEqual(rows.first?.durationDeltaSeconds, 1)
        let sc = #"{"url":"https://soundcloud.com/test/song","title":"阿婆说 Cover","uploader":"Singer","duration":250}"#
        XCTAssertEqual(PublicAudioSearch.decode(sc, source: .soundcloud, query: "song", originalDuration: 246).first?.uploader, "Singer")
        XCTAssertTrue(PublicAudioSearch.decode(sc, source: .youtube, query: "song", originalDuration: 246).isEmpty)
        XCTAssertFalse(AudioCandidateSource.youtube.accepts(URL(string: "https://youtube.com.evil.test/watch?v=x")!))
    }
    func testBilibili412DoesNotBlockYouTubeAndLosslessArchive() async throws {
        let youtube = row(), archive = row(.archiveOrg, codec: "FLAC", rate: 900)
        let result = try await PublicAudioSearch.aggregate(sources: [.youtube, .archiveOrg, .bilibili], original: original) { source in
            if source == .bilibili { throw SwiftTuneError.message("HTTP Error 412: Precondition Failed") }
            return source == .youtube ? [youtube] : [archive]
        }
        XCTAssertEqual(result.candidates.map(\.source), [.archiveOrg, .youtube])
        XCTAssertEqual(result.sources.count, 3)
        XCTAssertEqual(result.sources.first { $0.source == .bilibili }?.warning, "限流跳过")
        XCTAssertEqual(result.sources.first { $0.source == .youtube }?.count, 1)
    }
    func testAllEnabledProvidersEnterConcurrently() async throws {
        let barrier = SearchBarrier()
        let result = try await PublicAudioSearch.aggregate(sources: [.youtube, .archiveOrg, .soundcloud], original: original, timeout: 2) { _ in
            await barrier.arrive(); return []
        }
        XCTAssertEqual(result.sources.count, 3); XCTAssertTrue(result.sources.allSatisfy { $0.warning == nil })
    }
    func testOneSourceTimeoutDoesNotDiscardReadyCandidates() async throws {
        let youtube = row()
        let result = try await PublicAudioSearch.aggregate(sources: [.youtube, .bilibili], original: original, timeout: 0.03) { source in
            if source == .bilibili { try await Task.sleep(for: .seconds(10)) }; return [youtube]
        }
        XCTAssertEqual(result.candidates.count, 1); XCTAssertEqual(result.sources.first { $0.source == .bilibili }?.warning, "超时跳过")
    }
    func testCancellationPropagatesInsteadOfQuietFailure() async throws {
        let original = original
        let task = Task { try await PublicAudioSearch.aggregate(sources: [.youtube], original: original) { _ in try await Task.sleep(for: .seconds(10)); return [] } }
        task.cancel()
        do { _ = try await task.value; XCTFail("Expected cancellation") } catch is CancellationError {} catch { XCTFail("Wrong cancellation: \(error)") }
    }
    func testAllFailuresReturnSourceStatusesWithoutThrowingRedDeadEnd() async throws {
        let result = try await PublicAudioSearch.aggregate(sources: [.youtube, .bilibili], original: original) { _ in throw SwiftTuneError.message("HTTP 403") }
        XCTAssertTrue(result.candidates.isEmpty); XCTAssertEqual(result.sources.count, 2); XCTAssertTrue(result.sources.allSatisfy { $0.warning != nil })
    }
    func testNoSourcesReportsClearValidationButDirectLinkStillWorks() async throws {
        let service = QualityUpgradeService(session: session())
        let result = try await service.searchAll(query: "https://audio.example/song.flac", original: original, settings: .init(), sources: [])
        XCTAssertEqual(result.candidates.first?.source, .directURL); XCTAssertEqual(result.candidates.first?.directAudioURL?.pathExtension, "flac")
        do { _ = try await service.searchAll(query: "song", original: original, settings: .init(), sources: []); XCTFail() } catch { XCTAssertTrue(error.localizedDescription.contains("至少选择")) }
    }
    func testArchiveSearchParametersIdentifiersAndLosslessExtraction() throws {
        let url = ArchiveAudioSearch.searchURL("陈一发儿 阿婆说")
        let parts = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        XCTAssertTrue(parts.queryItems!.first { $0.name == "q" }!.value!.contains("mediatype:audio"))
        let ids = try ArchiveAudioSearch.identifiers(Data(#"{"response":{"docs":[{"identifier":"public-test"},{"identifier":"../invalid"}]}}"#.utf8))
        XCTAssertEqual(ids, ["public-test"])
        let data = Data(#"{"metadata":{"creator":["陈一发儿"],"title":"音乐"},"files":[{"name":"folder/01 阿婆说.flac","length":"4:07.00","size":"12345"},{"name":"阿婆说.wav","length":246},{"name":"song.mp3"},{"name":"../bad.flac"},{"name":"private.flac","private":"true"},{"name":"fake.flac","original":"source.mp3"}]}"#.utf8)
        let rows = try ArchiveAudioSearch.candidates(data, identifier: "public-test", originalDuration: 246)
        XCTAssertEqual(rows.count, 2); XCTAssertEqual(rows[0].audioCodec, "FLAC"); XCTAssertEqual(rows[1].audioCodec, "PCM")
        XCTAssertEqual(rows[0].fileSizeBytes, 12345); XCTAssertEqual(rows[0].durationDeltaSeconds, 1)
        XCTAssertEqual(rows[0].directAudioURL?.host, "archive.org"); XCTAssertTrue(rows[0].sourceURL.absoluteString.contains("%20"))
    }
    func testRestrictedArchiveItemsNeverExposeDownloadCandidates() throws {
        for flag in [#""is_dark":true,"# , #""is_restricted":true,"#] {
            let json = "{" + flag + #""metadata":{},"files":[{"name":"secret.flac"}]}"#
            XCTAssertTrue(try ArchiveAudioSearch.candidates(Data(json.utf8), identifier: "restricted", originalDuration: 100).isEmpty)
        }
        XCTAssertThrowsError(try ArchiveAudioSearch.identifiers(Data("not JSON".utf8)))
    }
    func testArchiveClientFetchesMetadataWithoutCredentials() async throws {
        let rows = try await ArchiveAudioSearch(session: session()).search(query: "陈一发儿 阿婆说", original: original)
        XCTAssertEqual(rows.count, 1); XCTAssertEqual(rows[0].source, .archiveOrg); XCTAssertEqual(rows[0].audioCodec, "FLAC")
    }
    func testRelevanceAcceptsChineseVariantsAndRejectsUnrelatedNoise() {
        var noise = row(.soundcloud, title: "Trap Beat 2026"); noise.uploader = "Random producer"
        var bracket = row(title: "【阿婆说】 Official Audio"); bracket.uploader = "Music"
        XCTAssertEqual(QualityRelevance.filter([noise, bracket], original: original).map(\.id), [bracket.id])
        let gem = Fixtures.track("光年之外", artist: "G.E.M.邓紫棋")
        var traditional = row(title: "鄧紫棋 - 光年之外"); traditional.uploader = "鄧紫棋"
        XCTAssertGreaterThan(QualityRelevance.score(traditional, for: gem), 0.9)
    }
    func testIrrelevantLosslessDoesNotOutrankCorrectSongAfterFiltering() {
        var noise = row(.archiveOrg, title: "Unrelated Symphony", codec: "FLAC", rate: 1200); noise.uploader = "Someone Else"
        let correct = row()
        XCTAssertEqual(QualityRelevance.filter([noise, correct], original: original).map(\.id), [correct.id])
    }
    func testRankingPrioritizesLosslessThenBitrateAndUsesMatchForTies() {
        var exact = row(); exact.relevanceScore = 1
        var artistOnly = row(title: "陈一发儿 其他歌"); artistOnly.relevanceScore = 0.25
        var lossless = row(.archiveOrg, codec: "FLAC", rate: 1000); lossless.relevanceScore = 0.75
        XCTAssertEqual(QualityUpgradeService.ranked([artistOnly, exact, lossless]).map(\.id), [lossless.id, exact.id, artistOnly.id])
        let close = row(duration: 247), far = row(rate: 320, duration: 280)
        XCTAssertEqual(QualityUpgradeService.ranked([far, close]).first?.id, far.id)
        XCTAssertEqual(QualityUpgradeService.ranked([far, close], by: .match).first?.id, close.id)
        XCTAssertEqual(QualityUpgradeService.ranked([artistOnly, exact, lossless], by: .match).first?.id, exact.id)
        XCTAssertTrue(far.hasSignificantDurationDifference); XCTAssertFalse(row(duration: 276).hasSignificantDurationDifference)
    }
    func testComparisonLossyToTrueFLACIsLosslessUpgrade() {
        XCTAssertEqual(QualityComparison(original: original, candidate: row(.archiveOrg, codec: "FLAC", rate: 1000)).verdict, .losslessUpgrade)
    }
    func testComparisonHigherRateAndEfficientOpusImproveLowMP3() {
        var old = original; old.metadata.bitrate = 128000
        XCTAssertEqual(QualityComparison(original: old, candidate: row(rate: 192)).verdict, .improved)
        old.metadata.bitrate = 192000
        XCTAssertEqual(QualityComparison(original: old, candidate: row(codec: "OPUS", rate: 160)).verdict, .improved)
    }
    func testComparison324kMP3And256kAACOr160kOpusAreEquivalent() {
        XCTAssertEqual(QualityComparison(original: original, candidate: row(rate: 256)).verdict, .equivalent)
        XCTAssertEqual(QualityComparison(original: original, candidate: row(codec: "OPUS", rate: 160)).verdict, .equivalent)
    }
    func testComparison128kAgainst324kClearlyWarns() {
        let result = QualityComparison(original: original, candidate: row(rate: 128))
        XCTAssertEqual(result.verdict, .lowerBitrate); XCTAssertTrue(result.label.contains("码率较低"))
        var old = original; old.metadata.codec = "FLAC"
        XCTAssertEqual(QualityComparison(original: old, candidate: row(rate: 320)).verdict, .lowerBitrate)
    }
    func testComparisonUsesProbedCodecRatherThanVideoClaim() {
        var candidate = row(codec: "FLAC", rate: 1400)
        var actual = AudioMetadata(); actual.codec = "OPUS"; actual.bitrate = 128000
        candidate.status = .ready(localURL: URL(fileURLWithPath: "/temporary/preview.m4a"), probedMetadata: actual)
        XCTAssertEqual(QualityComparison(original: original, candidate: candidate).verdict, .lowerBitrate)
    }
    func testLossyReplacementCannotBeForcedIntoFakeFLAC() {
        for codec in ["AAC", "OPUS", "MP3"] {
            var metadata = AudioMetadata(); metadata.codec = codec
            let ext = QualityReplacementCommand.outputExtension(metadata: metadata, preference: .flac)
            XCTAssertNotEqual(ext, "flac", codec)
            let args = QualityReplacementCommand.arguments(input: URL(fileURLWithPath: "/source"), output: URL(fileURLWithPath: "/output." + ext), original: original, candidate: metadata, artwork: nil)
            XCTAssertTrue(args.contains("copy")); XCTAssertFalse(args.contains("alac")); XCTAssertFalse(args.contains("flac"))
        }
    }
    func testWholeServiceUsesAllSourcesAndReturnsArchiveAndYouTubeDespite412() async throws {
        let root = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: root) }
        let binary = root.appendingPathComponent("yt-dlp")
        let script = """
        #!/bin/sh
        case "$*" in
          *bilisearch6:*) printf 'HTTP Error 412\\n' >&2; exit 1 ;;
          *ytsearch8:*) printf '%s\\n' '{"id":"abcdefghijk","title":"陈一发儿 阿婆说","duration":247,"channel":"陈一发儿"}' ;;
          *scsearch6:*) printf '%s\\n' '{"url":"https://soundcloud.com/test/noise","title":"Unrelated Trap Beat","uploader":"Nobody","duration":100}' ;;
        esac
        """
        try script.write(to: binary, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: binary.path)
        var settings = AppSettings(); settings.ytDLPPath = binary.path
        let result = try await QualityUpgradeService(paths: .init(root: root), session: session()).searchAll(query: "陈一发儿 阿婆说", original: original, settings: settings)
        XCTAssertEqual(result.sources.count, 4); XCTAssertEqual(result.candidates.map(\.source), [.archiveOrg, .youtube])
        XCTAssertEqual(result.sources.first { $0.source == .bilibili }?.warning, "限流跳过")
        XCTAssertEqual(result.sources.first { $0.source == .soundcloud }?.count, 0)
    }
    func testDirectArchiveAlbumExposesAllLosslessFilesWithoutSearchFilters() async throws {
        let result = try await QualityUpgradeService(session: session()).searchAll(query: "https://archive.org/details/album", original: original, settings: .init(), sources: [])
        XCTAssertEqual(result.candidates.count, 2)
        XCTAssertTrue(result.candidates.allSatisfy { $0.queryVariant == "直接链接" && $0.directAudioURL != nil })
    }
    func testArchiveProjectIdentifierEndingInFLACIsNotDownloadedAsAnAudioFile() async throws {
        let result = try await QualityUpgradeService(session: session()).searchAll(query: "https://archive.org/details/public-test.flac", original: original, settings: .init(), sources: [])
        let candidate = try XCTUnwrap(result.candidates.first)
        XCTAssertEqual(candidate.source, .archiveOrg)
        XCTAssertTrue(try XCTUnwrap(candidate.directAudioURL).path.hasPrefix("/download/public-test.flac/"))
        XCTAssertFalse(candidate.sourceURL.path.hasPrefix("/details/"))
    }
}
