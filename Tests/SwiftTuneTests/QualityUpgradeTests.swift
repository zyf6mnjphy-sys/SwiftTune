import XCTest
import AVFoundation
@testable import SwiftTuneCore
@testable import SwiftTune

final class QualityUpgradeTests: XCTestCase {
    func candidate(_ name: String = "测试版本", codec: String = "aac", bitrate: Int = 192, duration: Double = 100, id: String = "BV1234567890") -> QualityCandidate {
        QualityCandidate(title: name, sourceURL: URL(string: "https://www.bilibili.com/video/\(id)")!, duration: duration,
                         audioCodec: codec, bitrateKbps: bitrate, originalDuration: 100)
    }
    func testSearchRoundsAndCustomKeywordsArePassedAsOneArgument() {
        let track = Fixtures.track("光年之外", artist: "邓紫棋")
        var history = QualitySearchHistory()
        XCTAssertEqual(history.nextQuery(for: track), "邓紫棋 光年之外")
        XCTAssertEqual(history.nextQuery(for: track), "邓紫棋 光年之外 official audio")
        XCTAssertEqual(history.nextQuery(for: track), "邓紫棋 光年之外 FLAC")
        XCTAssertEqual(history.round, 3)
        let args = QualityUpgradeService.searchArguments(query: "歌名 ; $(echo literal)")
        XCTAssertEqual(args.last, "ytsearch8:歌名 ; $(echo literal)")
        XCTAssertTrue(args.contains("--flat-playlist")); XCTAssertTrue(args.contains("--dump-json"))
        XCTAssertFalse(args.contains("--cookies-from-browser"))
    }
    func testSeenAndSkippedURLsAreExcludedAcrossRoundsIncludingTrackingURLs() {
        var history = QualitySearchHistory()
        let a = candidate(), b = candidate(id: "BVabcdefghij")
        XCTAssertEqual(history.accept([a, a]).count, 1)
        var skipped = a; skipped.status = .skipped
        skipped.sourceURL = URL(string: "http://bilibili.com/video/BV1234567890/?spm_id_from=test&p=1")!
        XCTAssertEqual(history.accept([skipped, b]).map(\.id), [b.id])
        var page = a; page.sourceURL = URL(string: "https://www.bilibili.com/video/BV1234567890?p=2")!
        XCTAssertEqual(history.accept([page]).count, 1); XCTAssertEqual(history.seen.count, 3)
    }
    func testDurationAndQualityRanking() {
        let wrong = candidate("错版", codec: "flac", bitrate: 1500, duration: 180)
        let low = candidate("低码率", bitrate: 128, duration: 101), high = candidate("高码率", bitrate: 320, duration: 101)
        let lossless = candidate("无损", codec: "flac", bitrate: 900, duration: 102)
        XCTAssertEqual(QualityUpgradeService.ranked([wrong, low, high, lossless]).map(\.title), ["无损", "错版", "高码率", "低码率"])
        XCTAssertTrue(wrong.hasSignificantDurationDifference); XCTAssertFalse(candidate(duration: 120).hasSignificantDurationDifference)
        let far = candidate("较远", bitrate: 320, duration: 119), close = candidate("更近", bitrate: 256, duration: 101)
        XCTAssertEqual(QualityUpgradeService.ranked([far, close]).first?.title, "较远")
        XCTAssertEqual(QualityUpgradeService.ranked([far, close], by: .match).first?.title, "更近")
    }
    func testMeasuredSourceTakesPriorityOverRemoteAndTranscodedBitrates() {
        var measured = candidate("实测值", bitrate: 320)
        var m = AudioMetadata(); m.codec = "AAC"; m.bitrate = 96000
        measured.status = .ready(localURL: measured.sourceURL, probedMetadata: m)
        var wrapper = candidate("转封装", codec: "ALAC", bitrate: 1200)
        m.codec = "ALAC"; m.bitrate = 1200000; m.sourceCodec = "OPUS"; m.sourceBitrate = 128000
        wrapper.status = .ready(localURL: wrapper.sourceURL, probedMetadata: m)
        let lossless = candidate("无损", codec: "FLAC", bitrate: 0)
        let high = candidate("较高码率", bitrate: 256)
        let unknown = candidate("未知", codec: "", bitrate: 0)
        let result = QualityUpgradeService.ranked([measured, wrapper, high, unknown, lossless])
        XCTAssertEqual(result.map(\.id), [lossless.id, high.id, wrapper.id, measured.id, unknown.id])
    }
    func testMatchingIsSecondaryToBitrateAndSampleRateUnlessRequested() {
        var exact = candidate("准确", bitrate: 128); exact.relevanceScore = 1
        var a = candidate("版本 A", bitrate: 235); a.sampleRateHz = 44100
        var b = candidate("版本 B", bitrate: 235); b.sampleRateHz = 48000
        let rows = [exact, a, b]
        XCTAssertEqual(QualityUpgradeService.ranked(rows).map(\.id), [b.id, a.id, exact.id])
        XCTAssertEqual(QualityUpgradeService.ranked(rows, by: .match).map(\.id), [exact.id, b.id, a.id])
    }
    func testQualityClassificationKeepsLossySourceProvenance() {
        var track = Fixtures.track("测试", ext: "mp3"); track.metadata.bitrate = 128000
        XCTAssertTrue(track.isLowQuality); track.metadata.bitrate = 320000; XCTAssertEqual(track.qualityTier, .high)
        track.url = URL(fileURLWithPath: "/test.m4a"); track.metadata.codec = "ALAC"; XCTAssertTrue(track.isLossless)
        track.metadata.sourceCodec = "AAC"; track.metadata.sourceBitrate = 192000
        XCTAssertFalse(track.isLossless); XCTAssertEqual(track.qualityTier, .standard)
        XCTAssertTrue(track.qualitySummary.contains("AAC")); XCTAssertTrue(track.qualitySummary.contains("192k"))
    }
    func testCandidateJSONLinesOnlyAcceptPublicBilibili() {
        let json = """
        {"id":"BV1234567890","title":"版本一","uploader":"UP","duration":104,"acodec":"aac","abr":320,"asr":48000,"filesize":123456}
        {"url":"https://www.bilibili.com/video/BVabcdefghij","title":"版本二","duration":99}
        {"url":"https://untrusted.example/audio","title":"不接受"}
        not JSON
        """
        let result = QualityUpgradeService.decodeSearch(json, query: "自定关键词", originalDuration: 100)
        XCTAssertEqual(result.count, 2); XCTAssertEqual(result[0].durationDeltaSeconds, 4)
        XCTAssertEqual(result[0].audioCodec, "aac"); XCTAssertEqual(result[0].bitrateKbps, 320)
        XCTAssertEqual(result[0].fileSizeBytes, 123456); XCTAssertEqual(result[0].queryVariant, "自定关键词")
        XCTAssertEqual(result[1].qualityLabel, "等待探测")
    }
    func testPlatformAudioRatesExcludeVideoAndPreservePartialMetadata() {
        var row = candidate(codec: "", bitrate: 0)
        PublicAudioSearch.apply(["duration": 100, "vcodec": "h264", "tbr": 9000, "filesize": 112500000, "acodec": "mp4a.40.2"], to: &row)
        XCTAssertEqual(row.bitrateKbps, 0)
        XCTAssertEqual(row.fileSizeBytes, 0)
        XCTAssertEqual(row.qualityLabel, "AAC")
        PublicAudioSearch.apply(["vcodec": "none", "acodec": "opus", "asr": "48000", "filesize_approx": 1600000], to: &row)
        XCTAssertEqual(row.bitrateKbps, 128)
        XCTAssertEqual(row.sampleRateHz, 48000)
        XCTAssertEqual(row.qualityLabel, "OPUS · 约128k · 48.0 kHz")
        PublicAudioSearch.apply(["vcodec": "none", "acodec": "opus", "tbr": 135.5], to: &row)
        XCTAssertEqual(row.bitrateKbps, 135)
        XCTAssertEqual(row.sampleRateHz, 48000)
        XCTAssertFalse(row.needsInspection)
        PublicAudioSearch.apply(["acodec": "opus", "abr": 126.7, "formats": [["acodec": "aac", "abr": 320, "vcodec": "none"]]], to: &row)
        XCTAssertEqual(row.audioCodec, "opus")
        XCTAssertEqual(row.bitrateKbps, 126)
    }

    func testRemoteHintsCannotOverrideAuditionOrSkippedRows() {
        var row = candidate(codec: "", bitrate: 0)
        var update = row
        update.audioCodec = "opus"; update.bitrateKbps = 128; update.inspection = .complete
        let file = URL(fileURLWithPath: "/synthetic/preview.m4a")
        var metadata = AudioMetadata(); metadata.codec = "AAC"; metadata.bitrate = 230000
        for status in [QualityCandidateStatus.downloading, .skipped, .failed("error"), .ready(localURL: file, probedMetadata: metadata)] {
            row.status = status
            let previous = row
            row.applyInspection(update)
            XCTAssertEqual(row, previous)
            XCTAssertFalse(row.needsInspection)
        }
        XCTAssertEqual(row.qualityLabel, "实测 · AAC · 230k")
        XCTAssertFalse(QualityCandidate(title: "Local", sourceURL: file).needsInspection)
        XCTAssertFalse(QualityCandidate(title: "Direct", sourceURL: URL(string: "https://example.test/music.m4a")!).needsInspection)
    }

    func testReplacementArgumentsPreserveTagsAndCoverWithoutLossyReencodingAAC() {
        var original = Fixtures.track("原名"); original.metadata.album = "专辑"; original.metadata.year = 1992
        original.metadata.genre = "流行"; original.metadata.embeddedLyrics = "[00:00]歌词"
        var metadata = AudioMetadata(); metadata.codec = "AAC"
        let args = QualityReplacementCommand.arguments(input: URL(fileURLWithPath: "/preview.m4a"), output: URL(fileURLWithPath: "/out.m4a"), original: original, candidate: metadata, artwork: URL(fileURLWithPath: "/cover.png"))
        for value in ["copy", "title=原名", "artist=周杰伦", "album=专辑", "date=1992", "genre=流行", "lyrics=[00:00]歌词", "attached_pic"] { XCTAssertTrue(args.contains(value), value) }
        XCTAssertFalse(args.contains("-frames:v")); XCTAssertFalse(args.contains("-b:a"))
        metadata.codec = "FLAC"; XCTAssertEqual(QualityReplacementCommand.outputExtension(metadata: metadata, preference: .m4a), "flac")
    }
    func transaction(_ root: URL, sameExtension: Bool = false) throws -> (Track, Track) {
        let source = root.appendingPathComponent("歌手-歌名.mp3"); try Data("old bytes".utf8).write(to: source)
        let stage = root.appendingPathComponent(".swifttune-upgrade-\(UUID().uuidString).\(sameExtension ? "mp3" : "m4a")")
        try Data("new audio".utf8).write(to: stage)
        var old = Fixtures.track("歌名", artist: "歌手", ext: "mp3"); old.url = source; old.metadata.album = "原专辑"; old.metadata.year = 1992
        var new = Track(url: stage); new.metadata.duration = 102; new.metadata.codec = sameExtension ? "MP3" : "AAC"; new.metadata.bitrate = 320000
        return (old, new)
    }
    func mockTrash(_ root: URL) -> AudioTrashHandler {
        { source in
            let dir = root.appendingPathComponent("trash-" + UUID().uuidString)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
            let destination = dir.appendingPathComponent(source.lastPathComponent)
            try FileManager.default.moveItem(at: source, to: destination); return destination
        }
    }
    func testReplacementPreservesIdentityTagsLyricsAndRecoverableOriginal() throws {
        let root = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: root) }
        let (old, stage) = try transaction(root)
        let lyrics = old.url.deletingPathExtension().appendingPathExtension("lrc"); try Data("[00:01]歌词".utf8).write(to: lyrics)
        let result = try QualityUpgradeService().commitReplacement(original: old, staged: stage, trash: mockTrash(root))
        XCTAssertEqual(result.track.id, old.id); XCTAssertEqual(result.track.addedAt, old.addedAt)
        XCTAssertEqual(result.track.metadata.title, old.metadata.title); XCTAssertEqual(result.track.metadata.album, "原专辑"); XCTAssertEqual(result.track.metadata.year, 1992)
        XCTAssertEqual(result.track.metadata.bitrate, 320000); XCTAssertEqual(result.track.metadata.duration, 102)
        XCTAssertEqual(try Data(contentsOf: result.track.url), Data("new audio".utf8))
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(result.trashedURL)), Data("old bytes".utf8))
        XCTAssertEqual(result.trashedURL?.lastPathComponent, old.url.lastPathComponent)
        XCTAssertEqual(try String(contentsOf: lyrics, encoding: .utf8), "[00:01]歌词")
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.url.path)); XCTAssertFalse(FileManager.default.fileExists(atPath: stage.url.path))
    }
    func testSameExtensionAtomicSwapKeepsNamedOriginalInTrash() throws {
        let root = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: root) }
        let (old, stage) = try transaction(root, sameExtension: true)
        let result = try QualityUpgradeService().commitReplacement(original: old, staged: stage, trash: mockTrash(root))
        XCTAssertEqual(result.track.url, old.url); XCTAssertEqual(try Data(contentsOf: old.url), Data("new audio".utf8))
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(result.trashedURL)), Data("old bytes".utf8))
        XCTAssertEqual(result.trashedURL?.lastPathComponent, "歌手-歌名.mp3")
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: root.path).contains { $0.hasPrefix(".swifttune") })
    }
    func testConflictDisambiguatesAudioAndCopiesLyricsWithoutOverwriting() throws {
        let root = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: root) }
        let (old, stage) = try transaction(root)
        let conflict = old.url.deletingPathExtension().appendingPathExtension("m4a"); try Data("unrelated audio".utf8).write(to: conflict)
        let lyrics = old.url.deletingPathExtension().appendingPathExtension("lrc"); try Data("lyrics".utf8).write(to: lyrics)
        let result = try QualityUpgradeService().commitReplacement(original: old, staged: stage, trash: mockTrash(root))
        XCTAssertEqual(result.track.url.lastPathComponent, "歌手-歌名 (2).m4a")
        XCTAssertEqual(try String(contentsOf: conflict, encoding: .utf8), "unrelated audio")
        XCTAssertEqual(try String(contentsOf: result.track.url.deletingPathExtension().appendingPathExtension("lrc"), encoding: .utf8), "lyrics")
        XCTAssertTrue(FileManager.default.fileExists(atPath: lyrics.path))
    }
    func testTrashFailureRollsBackSameAndDifferentExtensions() throws {
        for same in [true, false] {
            let root = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: root) }
            let (old, stage) = try transaction(root, sameExtension: same)
            XCTAssertThrowsError(try QualityUpgradeService().commitReplacement(original: old, staged: stage, trash: { _ in throw SwiftTuneError.message("模拟废纸篓不可用") }))
            XCTAssertEqual(try String(contentsOf: old.url, encoding: .utf8), "old bytes")
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [old.url.lastPathComponent])
        }
    }
    func testLegacySidecarIsPreservedAndCopiedToNewStem() throws {
        let root = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: root) }
        let (old, stage) = try transaction(root)
        let legacy = old.url.appendingPathExtension("lrc"); try Data("legacy lyrics".utf8).write(to: legacy)
        let result = try QualityUpgradeService().commitReplacement(original: old, staged: stage, trash: mockTrash(root))
        XCTAssertEqual(try Data(contentsOf: result.track.url.deletingPathExtension().appendingPathExtension("lrc")), try Data(contentsOf: legacy))
    }
    func testDifferentDestinationLyricsAbortWithoutTouchingOriginal() throws {
        let root = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: root) }
        let (old, stage) = try transaction(root)
        try Data("lyrics".utf8).write(to: old.url.deletingPathExtension().appendingPathExtension("lrc"))
        try Data("different".utf8).write(to: root.appendingPathComponent("歌手-歌名 (2).lrc"))
        try Data("conflict".utf8).write(to: root.appendingPathComponent("歌手-歌名.m4a"))
        XCTAssertThrowsError(try QualityUpgradeService().commitReplacement(original: old, staged: stage, trash: mockTrash(root)))
        XCTAssertEqual(try String(contentsOf: old.url, encoding: .utf8), "old bytes")
    }
    func testSidecarBesideSymlinkIsPreservedWhenRealAudioIsUpgraded() throws {
        let root = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: root) }
        var (old, stage) = try transaction(root)
        let link = root.appendingPathComponent("音频快捷方式.mp3")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: old.url)
        old.url = link
        let sidecar = link.deletingPathExtension().appendingPathExtension("lrc"); try Data("symlink lyrics".utf8).write(to: sidecar)
        let result = try QualityUpgradeService().commitReplacement(original: old, staged: stage, trash: mockTrash(root))
        XCTAssertEqual(try Data(contentsOf: result.track.url.deletingPathExtension().appendingPathExtension("lrc")), try Data(contentsOf: sidecar))
        XCTAssertEqual(result.track.id, old.id)
        XCTAssertEqual(try String(contentsOf: XCTUnwrap(result.trashedURL), encoding: .utf8), "old bytes")
    }
    func testCleanupOnlyDeletesOwnedWorkspace() throws {
        let root = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: root) }
        let service = QualityUpgradeService(paths: .init(root: root)), workspace = service.workspace(trackID: UUID(), sessionID: UUID())
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        try service.cleanup(workspace: workspace); XCTAssertFalse(FileManager.default.fileExists(atPath: workspace.path))
        XCTAssertThrowsError(try service.cleanup(workspace: root)); XCTAssertTrue(FileManager.default.fileExists(atPath: root.path))
    }
    func testProcessRunnerTimeoutTerminatesProbe() async throws {
        let began = Date()
        do { _ = try await ProcessRunner.run(executable: URL(fileURLWithPath: "/bin/sleep"), arguments: ["10"], timeout: 0.1); XCTFail("expected timeout") }
        catch { XCTAssertTrue(error.localizedDescription.contains("超时")) }
        XCTAssertLessThan(Date().timeIntervalSince(began), 3)
    }
    func testSearchUsesInspectedFormatAndExcludesSeenWithMockBinary() async throws {
        let root = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: root) }
        let binary = root.appendingPathComponent("yt-dlp-mock")
        let script = """
        #!/bin/sh
        if [ "$2" = "--dump-json" ]; then
          printf '%s\\n' '{"url":"https://www.bilibili.com/video/BV1234567890"}'
        else
          printf '%s\\n' '{"id":"BV1234567890","title":"真实视频标题","uploader":"测试 UP","duration":100,"acodec":"aac","abr":320,"asr":48000}'
        fi
        """
        try script.write(to: binary, atomically: true, encoding: .utf8); try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: binary.path)
        var settings = AppSettings(); settings.ytDLPPath = binary.path
        let service = QualityUpgradeService(paths: .init(root: root))
        let first = try await service.search(query: "自定", original: Fixtures.track("真实视频标题", artist: "测试 UP"), settings: settings, sources: [.bilibili])
        XCTAssertEqual(first.count, 1); XCTAssertEqual(first.first?.bitrateKbps, 320)
        XCTAssertEqual(first.first?.title, "真实视频标题"); XCTAssertEqual(first.first?.uploader, "测试 UP")
        let next = try await service.search(query: "换一批", original: Fixtures.track("真实视频标题", artist: "测试 UP"), settings: settings, excluding: Set(first.map { QualityUpgradeService.sourceKey($0.sourceURL) }), sources: [.bilibili])
        XCTAssertTrue(next.isEmpty)
    }
    func testPublicRateLimitIsActionableAndNotAnAuthenticationBypass() {
        let error = QualityUpgradeService.publicMediaError(SwiftTuneError.message("HTTP Error 412: Precondition Failed"))
        XCTAssertTrue(error.localizedDescription.contains("HTTP 412")); XCTAssertTrue(error.localizedDescription.contains("导入本地音频"))
    }
    @MainActor func testAuditionSuppressesMainPlaybackAndSwitchesAtSamePosition() async {
        let main = AudioPlayerEngine(audioEnabled: false, mediaCommandsEnabled: false)
        let a = Fixtures.track("原版"), b = Fixtures.track("候选", duration: 90)
        main.play([a]); main.beginAudition(); XCTAssertFalse(main.isPlaying); main.resume(); XCTAssertFalse(main.isPlaying)
        main.play([a, b]); main.next(); XCTAssertFalse(main.isPlaying)
        let audition = AuditionPlayer(original: a, audioEnabled: false); XCTAssertFalse(audition.engine.isPlaying)
        audition.setCandidate(b); audition.engine.seek(to: 40); audition.select(.candidate, autoplay: true)
        XCTAssertEqual(audition.engine.currentTime, 40); XCTAssertEqual(audition.engine.currentTrack?.id, b.id)
        audition.select(.original); XCTAssertEqual(audition.engine.currentTime, 40); XCTAssertTrue(audition.engine.isPlaying)
        audition.stop(); main.endAudition(); main.resume(); XCTAssertTrue(main.isPlaying)
    }
    @MainActor func testAppReplacementKeepsPlaylistSessionSelectionAndQueue() async throws {
        let root = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: root) }
        let engine = AudioPlayerEngine(audioEnabled: false, mediaCommandsEnabled: false)
        let model = AppModel(paths: .init(root: root), player: engine, loadFromDisk: false, keyPresence: false)
        let old = Fixtures.track("歌名", ext: "mp3")
        model.tracks = [old]; model.playlists = [Playlist(name: "收藏", trackIDs: [old.id])]; model.selectedTrackID = old.id
        var row = ImportTrack(title: "歌名"); row.matchedTrackID = old.id; model.session = ImportSession(video: VideoInfo(title: "歌单"), tracks: [row])
        engine.play([old, old]); engine.seek(to: 32); engine.beginAudition()
        var upgraded = old; upgraded.url = URL(fileURLWithPath: "/synthetic/new.flac"); upgraded.metadata.codec = "FLAC"
        model.applyQualityReplacement(QualityReplacementResult(track: upgraded))
        XCTAssertEqual(model.tracks.map(\.id), [old.id]); XCTAssertEqual(model.playlists[0].trackIDs, [old.id])
        XCTAssertEqual(model.session?.tracks[0].matchedTrackID, old.id); XCTAssertEqual(model.selectedTrackID, old.id)
        XCTAssertTrue(engine.queue.allSatisfy { $0.url == upgraded.url }); XCTAssertEqual(engine.currentTime, 32); XCTAssertFalse(engine.isPlaying)
        await model.flush()
    }
    @MainActor func testClosingCancelsPreparationAndKeepsImportedLocalFile() async throws {
        let root = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: root) }
        let local = root.appendingPathComponent("fixture.flac"); try Fixtures.flac.write(to: local)
        let main = AudioPlayerEngine(audioEnabled: false, mediaCommandsEnabled: false)
        let controller = QualityUpgradeController(original: Fixtures.track("原版"), paths: .init(root: root), settings: .init(), mainPlayer: main, audioEnabled: false) { _ in XCTFail("no replacement requested") }
        controller.addLocalCandidate(local); controller.close(); await controller.cleanupTask?.value
        XCTAssertFalse(main.auditionActive); XCTAssertFalse(FileManager.default.fileExists(atPath: controller.workspace.path))
        XCTAssertEqual(try Data(contentsOf: local), Fixtures.flac)
    }
}
