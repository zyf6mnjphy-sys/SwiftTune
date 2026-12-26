import XCTest
@testable import SwiftTuneCore

final class MislabeledAudioTests: XCTestCase {
    @MainActor func testM4AWithMP3NamePlaysWithoutRenamingOrReencoding() async throws {
        let root = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: root) }
        let source = try await QualityAudioIntegrationTests().tone(root, name: "original.m4a", codec: "aac")
        let url = root.appendingPathComponent("误标歌曲.MP3")
        try FileManager.default.moveItem(at: source, to: url)
        let bytes = try Data(contentsOf: url)
        let reader = AudioMetadataReader(paths: AppPaths(root: root.appendingPathComponent("cache")))
        let track = try await reader.read(url)
        XCTAssertEqual(track.format, "M4A")
        XCTAssertEqual(track.metadata.codec, "AAC")
        XCTAssertEqual(track.metadata.sampleRate, 48000)
        XCTAssertEqual(track.metadata.duration, 2, accuracy: 0.1)
        XCTAssertFalse(track.isLossless)

        // A pre-fix library entry can still be played before its cache is updated.
        var cached = track
        cached.metadata = AudioMetadata(title: "手动编辑", artist: "手动填写")
        cached.metadataEdited = true
        let engine = AudioPlayerEngine(mediaCommandsEnabled: false)
        engine.muted = true
        engine.prepare(cached)
        await engine.waitForPreparation()
        XCTAssertNil(engine.error)
        XCTAssertEqual(engine.duration, 2, accuracy: 0.1)
        engine.seek(to: 0.5)
        engine.resume()
        XCTAssertTrue(engine.isPlaying)
        engine.pause()
        XCTAssertEqual(engine.currentTrack?.url, url)
        await engine.shutdown()

        let restored = await AudioMetadataReader.resolvingMissingFormats(in: [cached])
        let rescan = try await LibraryScanner(paths: reader.paths).scan(roots: [LibraryRoot(url: root)], existing: [cached])
        XCTAssertEqual(restored, rescan.tracks)
        let refreshed = try XCTUnwrap(restored.first)
        XCTAssertEqual(refreshed.id, cached.id)
        XCTAssertEqual(refreshed.url, url)
        XCTAssertEqual(refreshed.metadata.title, "手动编辑")
        XCTAssertEqual(refreshed.metadata.artist, "手动填写")
        XCTAssertEqual(refreshed.metadata.codec, "AAC")
        XCTAssertEqual(refreshed.format, "M4A")
        XCTAssertEqual(refreshed.metadata.duration, 2, accuracy: 0.1)
        XCTAssertGreaterThan(refreshed.metadata.bitrate, 0)
        XCTAssertEqual(try Data(contentsOf: url), bytes)
    }

    func testRealMP3AndInvalidBytesAreNotRelabeled() async throws {
        let root = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: root) }
        let mp3 = try await QualityAudioIntegrationTests().tone(root, name: "valid.mp3", codec: "libmp3lame")
        let broken = root.appendingPathComponent("broken.mp3")
        try Data("invalid audio".utf8).write(to: broken)
        let originals = [Track(url: mp3), Track(url: broken)]
        let resolved = await AudioMetadataReader.resolvingMissingFormats(in: originals)
        XCTAssertEqual(resolved, originals)
        XCTAssertTrue(try MislabeledAudio.player(for: mp3).duration > 0)
        XCTAssertThrowsError(try MislabeledAudio.player(for: broken))
    }
}
