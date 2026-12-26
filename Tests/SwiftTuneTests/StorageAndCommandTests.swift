import XCTest
@testable import SwiftTuneCore

final class StorageAndCommandTests: XCTestCase {
    func testSafeFilenamePreventsTraversalAndReservedCharacters() {
        XCTAssertEqual(SafeFilename.sanitize("../../甲/乙:丙\n"), "_.._甲_乙_丙_")
        XCTAssertEqual(SafeFilename.sanitize("..."), "未命名")
        XCTAssertFalse(SafeFilename.sanitize("A\\B/C:*?<>|\"").contains("/"))
        XCTAssertLessThanOrEqual(SafeFilename.sanitize(String(repeating: "歌", count: 500)).count, 100)
        XCTAssertLessThanOrEqual(SafeFilename.sanitize(String(repeating: "歌", count: 500)).utf8.count, 180)
    }
    func testTrackFilenameNumberingAndUnicode() {
        XCTAssertEqual(SafeFilename.trackName(index: 2, artist: "邓紫棋", title: "光年之外", format: .flac), "02 邓紫棋 - 光年之外.flac")
    }
    func testSliceArgumentsAccurateAudioInputSeekAndTags() throws {
        let track = ImportTrack(title: "歌;$(bad)", artist: "甲", year: 1992, genre: "流行", startSeconds: 15.25, endSeconds: 80.5)
        let args = try SliceCommand.arguments(input: URL(fileURLWithPath: "/tmp/in.m4a"), output: URL(fileURLWithPath: "/tmp/out.m4a"), track: track, album: "合集", index: 1, format: .m4a)
        XCTAssertEqual(args[try XCTUnwrap(args.firstIndex(of: "-ss")) + 1], "15.250")
        XCTAssertEqual(args[try XCTUnwrap(args.firstIndex(of: "-to")) + 1], "80.500")
        XCTAssertLessThan(try XCTUnwrap(args.firstIndex(of: "-ss")), try XCTUnwrap(args.firstIndex(of: "-i")))
        XCTAssertTrue(args.contains("title=歌;$(bad)")); XCTAssertTrue(args.contains("date=1992")); XCTAssertTrue(args.contains("256k"))
        XCTAssertEqual(args.last, "/tmp/out.m4a")
    }
    func testFLACCoverArgumentMapping() throws {
        let args = try SliceCommand.arguments(input: URL(fileURLWithPath: "/tmp/in"), output: URL(fileURLWithPath: "/tmp/out.flac"), track: .init(title: "a"), album: "b", index: 1, format: .flac, artwork: URL(fileURLWithPath: "/tmp/cover.png"))
        XCTAssertTrue(args.contains("1:v:0")); XCTAssertTrue(args.contains("attached_pic")); XCTAssertTrue(args.contains("flac")); XCTAssertFalse(args.contains("256k"))
    }
    func testSliceRejectsIncompleteReversedAndInfiniteTimes() {
        for track in [ImportTrack(title: "a", startSeconds: 2), ImportTrack(title: "a", startSeconds: 20, endSeconds: 10), ImportTrack(title: "a", startSeconds: 0, endSeconds: .infinity)] {
            XCTAssertThrowsError(try SliceCommand.arguments(input: URL(fileURLWithPath: "/tmp/in"), output: URL(fileURLWithPath: "/tmp/out"), track: track, album: "b", index: 1, format: .m4a))
        }
    }
    func testAtomicJSONRoundtripAndSchemaVersion() async throws {
        let dir = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: dir) }
        let store = JSONStore(paths: .init(root: dir)), tracks = [Fixtures.track("晴天")]
        try await store.save(tracks, name: "library")
        let restored: [Track] = try await store.load("library", default: [])
        XCTAssertEqual(restored, tracks)
        let document = try JSONSerialization.jsonObject(with: Data(contentsOf: dir.appendingPathComponent("library.json"))) as? [String: Any]
        XCTAssertEqual(document?["schemaVersion"] as? Int, 1)
        try await store.save([Track](), name: "library")
        let empty: [Track] = try await store.load("library", default: [])
        XCTAssertTrue(empty.isEmpty)
    }
    func testUnknownSchemaAndCorruptionDoNotSilentlyReset() async throws {
        let dir = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: dir) }
        let store = JSONStore(paths: .init(root: dir))
        let url = dir.appendingPathComponent("settings.json"), original = Data(#"{"schemaVersion":99,"value":[]}"#.utf8)
        try original.write(to: url)
        do { let _: [Track] = try await store.load("settings", default: []); XCTFail("Should reject unknown schema") } catch {}
        XCTAssertEqual(try Data(contentsOf: url), original)
        try Data("{broken".utf8).write(to: url)
        do { let _: [Track] = try await store.load("settings", default: []); XCTFail("Should reject corrupt file") } catch {}
    }
    func testBinaryLocatorOverrideAndPATH() throws {
        XCTAssertEqual(BinaryLocator.locate("anything", override: "/usr/bin/true")?.path, "/usr/bin/true")
        XCTAssertNil(BinaryLocator.locate("ffmpeg", override: "/missing/ffmpeg"))
        XCTAssertEqual(BinaryLocator.locate("sh", environment: ["PATH": "/bin"])?.path, "/bin/sh")
    }
    func testHomebrewBinariesDetected() throws {
        XCTAssertEqual(try XCTUnwrap(BinaryLocator.locate("yt-dlp")).path, "/opt/homebrew/bin/yt-dlp")
        XCTAssertEqual(try XCTUnwrap(BinaryLocator.locate("ffmpeg")).path, "/opt/homebrew/bin/ffmpeg")
    }
    func testTimeFormattingAndValidation() {
        XCTAssertEqual(TimeText.format(3735), "1:02:15"); XCTAssertEqual(TimeText.parse("1:02:15.5"), 3735.5)
        XCTAssertNil(TimeText.parse("00:90")); XCTAssertNil(TimeText.parse("NaN")); XCTAssertEqual(TimeText.format(.nan), "0:00")
    }
    func testProcessRunnerArgumentsAreNotShellExpanded() async throws {
        let result = try await ProcessRunner.run(executable: URL(fileURLWithPath: "/usr/bin/printf"), arguments: ["%s", "$(echo unsafe); *"])
        XCTAssertEqual(result.stdout, "$(echo unsafe); *")
    }
    func testProcessRunnerFailureAndCancellation() async throws {
        do { _ = try await ProcessRunner.run(executable: URL(fileURLWithPath: "/usr/bin/false"), arguments: []); XCTFail("Expected failure") } catch {}
        let start = Date()
        let task = Task { try await ProcessRunner.run(executable: URL(fileURLWithPath: "/bin/sleep"), arguments: ["10"]) }
        try await Task.sleep(for: .milliseconds(100)); task.cancel()
        do { _ = try await task.value; XCTFail("Expected cancellation") } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertLessThan(Date().timeIntervalSince(start), 4)
    }
    func testLyricsSidecarBeforeEmbeddedAndCache() throws {
        let dir = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: dir) }
        let paths = AppPaths(root: dir.appendingPathComponent("app")); try paths.prepare()
        var track = Fixtures.track("测试"); track.url = dir.appendingPathComponent("测试.flac"); track.metadata.embeddedLyrics = "[00:01]内嵌"
        let service = LyricsService(paths: paths)
        XCTAssertEqual(service.local(for: track)?.source, "内嵌歌词")
        try Data("[00:03]缓存".utf8).write(to: paths.lyrics.appendingPathComponent(track.id.uuidString + ".lrc"))
        XCTAssertEqual(service.local(for: track)?.source, "内嵌歌词")
        try Data("[00:02]旁文件".utf8).write(to: track.url.deletingPathExtension().appendingPathExtension("lrc"))
        XCTAssertEqual(service.local(for: track)?.lines.first?.text, "旁文件")
    }
}
