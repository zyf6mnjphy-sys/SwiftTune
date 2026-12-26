import XCTest
import AVFoundation
@testable import SwiftTuneCore

final class QualityAudioIntegrationTests: XCTestCase {
    func tone(_ root: URL, name: String, codec: String) async throws -> URL {
        let file = root.appendingPathComponent(name)
        var args = ["-hide_banner", "-nostdin", "-y", "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=48000:duration=2", "-c:a", codec]
        if codec == "aac" || codec == "libmp3lame" { args += ["-b:a", "128k"] }
        args += [file.path]
        _ = try await ProcessRunner.run(executable: BinaryLocator.require("ffmpeg"), arguments: args, timeout: 10)
        return file
    }
    func ready(_ url: URL, original: Track, root: URL) async throws -> QualityCandidate {
        let service = QualityUpgradeService(paths: .init(root: root.appendingPathComponent("cache")))
        let row = QualityCandidate(title: "合成候选", sourceURL: url, originalDuration: original.metadata.duration)
        return try await service.prepare(row, workspace: service.workspace(trackID: original.id, sessionID: UUID()), settings: .init())
    }
    func trash(_ root: URL) -> AudioTrashHandler {
        { url in
            let directory = root.appendingPathComponent("Mock Trash/" + UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let result = directory.appendingPathComponent(url.lastPathComponent)
            try FileManager.default.moveItem(at: url, to: result); return result
        }
    }
    func testRealReplacementEmbedsOriginalArtworkTagsAndSyncsNutstore() async throws {
        let root = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: root) }
        let originalURL = try await tone(root, name: "原版.mp3", codec: "libmp3lame")
        let originalData = try Data(contentsOf: originalURL)
        let cache = AppPaths(root: root.appendingPathComponent("cache"))
        var original = try await AudioMetadataReader(paths: cache).read(originalURL)
        original.metadata.title = "保留歌名"; original.metadata.artist = "保留歌手"; original.metadata.album = "保留专辑"
        original.metadata.year = 1992; original.metadata.genre = "流行"; original.metadata.embeddedLyrics = "[00:01]内嵌歌词"
        // Existing integration helper creates a real FLAC with a tiny embedded picture.
        let candidateURL = try await AudioIntegrationTests().makeTone(root, cover: true)
        let candidateTrack = try await AudioMetadataReader(paths: cache).read(candidateURL)
        original.metadata.artworkPath = candidateTrack.metadata.artworkPath
        let sidecar = originalURL.deletingPathExtension().appendingPathExtension("lrc"); try Data("[00:01]保留歌词".utf8).write(to: sidecar)
        let nutstore = root.appendingPathComponent("Nutstore/音乐"); try FileManager.default.createDirectory(at: nutstore, withIntermediateDirectories: true)
        var settings = AppSettings(); settings.autoSyncToNutstore = true; settings.nutstoreSyncFolder = nutstore.path
        let candidate = try await ready(candidateURL, original: original, root: root)
        let result = try await QualityUpgradeService(paths: cache).replaceTrackAudio(original: original, candidate: candidate, settings: settings, trash: trash(root))
        XCTAssertEqual(result.track.id, original.id); XCTAssertEqual(result.track.url.pathExtension, "flac"); XCTAssertNil(result.warning)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(result.trashedURL)), originalData)
        let flac = try FLACMetadataParser.parse(url: result.track.url)
        XCTAssertEqual(flac.duration, 2, accuracy: 0.01); XCTAssertEqual(flac.comments["TITLE"], "保留歌名")
        XCTAssertEqual(flac.comments["ARTIST"], "保留歌手"); XCTAssertEqual(flac.comments["ALBUM"], "保留专辑")
        XCTAssertEqual(flac.comments["DATE"], "1992"); XCTAssertEqual(flac.comments["GENRE"], "流行"); XCTAssertNotNil(flac.artwork)
        XCTAssertEqual(flac.comments["LYRICS"], "[00:01]内嵌歌词")
        let sync = try XCTUnwrap(result.syncResult)
        XCTAssertTrue(try NutstoreSyncService.filesMatch(result.track.url, sync.destinationURL))
        XCTAssertEqual(try String(contentsOf: XCTUnwrap(sync.sidecarURL), encoding: .utf8), "[00:01]保留歌词")
        XCTAssertTrue((result.track.syncedCopyURLs ?? []).contains(sync.destinationURL))
        let player = try AVAudioPlayer(contentsOf: result.track.url); XCTAssertTrue(player.prepareToPlay())
    }
    func testAACReplacementCopiesBitstreamAndKeepsSamePathRecoverable() async throws {
        let root = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: root) }
        let oldURL = try await tone(root, name: "原版.m4a", codec: "aac"), newURL = try await tone(root, name: "候选.m4a", codec: "aac")
        let paths = AppPaths(root: root.appendingPathComponent("cache")), reader = AudioMetadataReader(paths: AppPaths(root: root.appendingPathComponent("cache")))
        let original = try await reader.read(oldURL)
        let candidate = try await ready(newURL, original: original, root: root)
        let result = try await QualityUpgradeService(paths: paths).replaceTrackAudio(original: original, candidate: candidate, settings: .init(), trash: trash(root))
        XCTAssertEqual(result.track.url, oldURL); XCTAssertEqual(result.track.id, original.id)
        XCTAssertEqual(result.track.metadata.codec, "AAC"); XCTAssertFalse(result.track.isLossless)
        XCTAssertEqual(result.track.metadata.duration, 2, accuracy: 0.1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(result.trashedURL).path))
    }
    func testLossySourceStaysAACDespiteFLACPreference() async throws {
        let root = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: root) }
        let oldURL = try await tone(root, name: "原版.mp3", codec: "libmp3lame"), newURL = try await tone(root, name: "候选.m4a", codec: "aac")
        let paths = AppPaths(root: root.appendingPathComponent("cache"))
        let original = try await AudioMetadataReader(paths: paths).read(oldURL), candidate = try await ready(newURL, original: original, root: root)
        var settings = AppSettings(); settings.outputFormat = .flac
        let result = try await QualityUpgradeService(paths: paths).replaceTrackAudio(original: original, candidate: candidate, settings: settings, trash: trash(root))
        XCTAssertEqual(result.track.format, "M4A"); XCTAssertEqual(result.track.metadata.codec, "AAC"); XCTAssertNil(result.track.metadata.sourceCodec)
        XCTAssertFalse(result.track.isLossless); XCTAssertTrue(result.track.qualitySummary.contains("AAC"))
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(1)], ofItemAtPath: result.track.url.path)
        let scan = try await LibraryScanner(paths: paths).scan(roots: [LibraryRoot(url: root)], existing: [result.track])
        let rescanned = try XCTUnwrap(scan.tracks.first { $0.id == original.id })
        XCTAssertEqual(rescanned.metadata.codec, "AAC"); XCTAssertFalse(rescanned.isLossless)
    }
    func testSyncFailureIsNonfatalAfterCommittedUpgrade() async throws {
        let root = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: root) }
        let oldURL = try await tone(root, name: "原版.mp3", codec: "libmp3lame"), newURL = try await tone(root, name: "候选.flac", codec: "flac")
        let paths = AppPaths(root: root.appendingPathComponent("cache"))
        let original = try await AudioMetadataReader(paths: paths).read(oldURL), candidate = try await ready(newURL, original: original, root: root)
        var settings = AppSettings(); settings.autoSyncToNutstore = true; settings.nutstoreSyncFolder = root.appendingPathComponent("missing").path
        let result = try await QualityUpgradeService(paths: paths).replaceTrackAudio(original: original, candidate: candidate, settings: settings, trash: trash(root))
        XCTAssertEqual(result.track.id, original.id); XCTAssertTrue(FileManager.default.fileExists(atPath: result.track.url.path))
        XCTAssertNotNil(result.warning); XCTAssertNil(result.syncResult)
    }
    func testLocalPreviewIsOwnedAndNativeAndNeverModifiesSelectedFile() async throws {
        let root = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: root) }
        let url = try await tone(root, name: "本地.m4a", codec: "aac"), bytes = try Data(contentsOf: url)
        let candidate = try await ready(url, original: Fixtures.track("测试", duration: 2), root: root)
        let preview = try XCTUnwrap(candidate.preview)
        XCTAssertNotEqual(preview.url, url); XCTAssertEqual(preview.metadata.codec, "AAC")
        XCTAssertEqual(preview.metadata.sampleRate, 48000); XCTAssertGreaterThan(preview.metadata.bitrate, 100000)
        XCTAssertEqual(preview.metadata.duration, 2, accuracy: 0.1); XCTAssertEqual(try Data(contentsOf: url), bytes)
        XCTAssertTrue(try AVAudioPlayer(contentsOf: preview.url).prepareToPlay())
    }
    func testReplacementAlreadyInsideNutstoreSkipsSelfSync() async throws {
        let root = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: root) }
        let target = root.appendingPathComponent("Nutstore"); try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        let oldURL = try await tone(target, name: "原版.mp3", codec: "libmp3lame"), newURL = try await tone(root, name: "候选.flac", codec: "flac")
        let paths = AppPaths(root: root.appendingPathComponent("cache"))
        let original = try await AudioMetadataReader(paths: paths).read(oldURL), candidate = try await ready(newURL, original: original, root: root)
        var settings = AppSettings(); settings.autoSyncToNutstore = true; settings.nutstoreSyncFolder = target.path
        let result = try await QualityUpgradeService(paths: paths).replaceTrackAudio(original: original, candidate: candidate, settings: settings, trash: trash(root))
        XCTAssertTrue(try XCTUnwrap(result.syncResult).skippedAlreadyInside)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: target.path), ["原版.flac"])
    }
    func testPublicCandidateDownloadUsesOwnedWorkspaceAndRealProbe() async throws {
        let root = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: root) }
        let fixture = try await tone(root, name: "public.flac", codec: "flac")
        let mock = root.appendingPathComponent("yt-dlp")
        let quotedFixture = "'" + fixture.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let script = """
        #!/bin/sh
        while [ "$#" -gt 0 ]; do
          if [ "$1" = "-o" ]; then shift; target="$1"; fi
          shift
        done
        target="${target%.*}.flac"
        /bin/cp \(quotedFixture) "$target"
        printf '[download] 100%%\\n' >&2
        printf '%s\\n' "$target"
        """
        try script.write(to: mock, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: mock.path)
        var settings = AppSettings(); settings.ytDLPPath = mock.path
        let service = QualityUpgradeService(paths: .init(root: root.appendingPathComponent("cache")))
        let workspace = service.workspace(trackID: UUID(), sessionID: UUID())
        let row = QualityCandidate(title: "公开版本", sourceURL: URL(string: "https://www.bilibili.com/video/BV1234567890")!, originalDuration: 2)
        let ready = try await service.prepare(row, workspace: workspace, settings: settings)
        let preview = try XCTUnwrap(ready.preview)
        XCTAssertTrue(LibraryFileIdentity.contains(preview.url, in: workspace)); XCTAssertEqual(preview.metadata.codec, "FLAC")
        XCTAssertEqual(preview.metadata.sampleRate, 48000); XCTAssertEqual(ready.durationDeltaSeconds, 0, accuracy: 0.1)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(ready.downloadedURL)), try Data(contentsOf: fixture))
        try service.cleanup(workspace: workspace); XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.path))
    }
    func testFailedLocalProbeCanBeRetriedWithoutStaleFileCollision() async throws {
        let root = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: root) }
        let local = root.appendingPathComponent("retry.flac"); try Data("not audio".utf8).write(to: local)
        let service = QualityUpgradeService(paths: .init(root: root.appendingPathComponent("cache")))
        let workspace = service.workspace(trackID: UUID(), sessionID: UUID())
        let row = QualityCandidate(title: "本地重试", sourceURL: local, originalDuration: 2)
        do { _ = try await service.prepare(row, workspace: workspace, settings: .init()); XCTFail("invalid audio should fail") } catch {}
        _ = try await tone(root, name: "retry.flac", codec: "flac")
        let result = try await service.prepare(row, workspace: workspace, settings: .init())
        XCTAssertNotNil(result.preview); XCTAssertEqual(result.audioCodec, "FLAC")
    }
    func testOpusPreviewUsesDisposableDecodeAndKeepsActualSourceQuality() async throws {
        let root = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: root) }
        let url = try await tone(root, name: "native.opus", codec: "libopus")
        let bytes = try Data(contentsOf: url)
        let candidate = try await ready(url, original: Fixtures.track("原版", ext: "mp3", duration: 2), root: root)
        let preview = try XCTUnwrap(candidate.preview)
        XCTAssertEqual(preview.metadata.codec, "OPUS"); XCTAssertEqual(preview.url.pathExtension, "m4a")
        XCTAssertEqual(candidate.downloadedURL?.pathExtension, "opus"); XCTAssertEqual(try Data(contentsOf: url), bytes)
        XCTAssertTrue(try AVAudioPlayer(contentsOf: preview.url).prepareToPlay())
    }
    func testOpusReplacementPreservesPacketsMetadataLyricsCoverAndIdentity() async throws {
        let root = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: root) }
        let oldURL = try await tone(root, name: "original.mp3", codec: "libmp3lame"), opus = try await tone(root, name: "candidate.opus", codec: "libopus")
        let paths = AppPaths(root: root.appendingPathComponent("cache"))
        var original = try await AudioMetadataReader(paths: paths).read(oldURL)
        original.metadata.title = "保留标题"; original.metadata.artist = "保留歌手"; original.metadata.album = "保留专辑"
        original.metadata.year = 1992; original.metadata.genre = "流行"
        let artTone = try await AudioIntegrationTests().makeTone(root, cover: true)
        original.metadata.artworkPath = try await AudioMetadataReader(paths: paths).read(artTone).metadata.artworkPath
        let lrc = oldURL.deletingPathExtension().appendingPathExtension("lrc"); try Data("[00:00]歌词保留".utf8).write(to: lrc)
        let candidate = try await ready(opus, original: original, root: root)
        var settings = AppSettings(); settings.outputFormat = .flac
        let result = try await QualityUpgradeService(paths: paths).replaceTrackAudio(original: original, candidate: candidate, settings: settings, trash: trash(root))
        XCTAssertEqual(result.track.id, original.id); XCTAssertEqual(result.track.format, "OPUS"); XCTAssertEqual(result.track.metadata.codec, "OPUS")
        XCTAssertFalse(result.track.isLossless); XCTAssertNotNil(result.track.metadata.artworkPath)
        XCTAssertEqual(try String(contentsOf: result.track.url.deletingPathExtension().appendingPathExtension("lrc"), encoding: .utf8), "[00:00]歌词保留")
        let ffmpeg = try BinaryLocator.require("ffmpeg")
        func hash(_ url: URL) async throws -> String {
            try await ProcessRunner.run(executable: ffmpeg, arguments: ["-v", "error", "-i", url.path, "-map", "0:a:0", "-c:a", "copy", "-f", "hash", "-hash", "sha256", "-"], timeout: 10).stdout
        }
        let sourceHash = try await hash(opus), replacementHash = try await hash(result.track.url)
        XCTAssertEqual(sourceHash, replacementHash)
        let dump = try await ProcessRunner.run(executable: BinaryLocator.require("ffprobe"), arguments: ["-v", "error", "-show_streams", "-of", "json", result.track.url.path], timeout: 10)
        XCTAssertTrue(dump.stdout.contains("保留标题")); XCTAssertTrue(dump.stdout.contains("保留歌手"))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(dump.stdout.utf8)) as? [String: Any])
        let streams = try XCTUnwrap(json["streams"] as? [[String: Any]])
        XCTAssertTrue(streams.contains { ($0["disposition"] as? [String: Int])?["attached_pic"] == 1 })
    }
    @MainActor func testPreservedOpusPlaysThroughNativeCoreAudioCache() async throws {
        let root = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: root) }
        let opus = try await tone(root, name: "native.opus", codec: "libopus")
        let track = try await AudioMetadataReader(paths: .init(root: root.appendingPathComponent("cache"))).read(opus)
        let engine = AudioPlayerEngine(mediaCommandsEnabled: false)
        engine.prepare(track); await engine.waitForPreparation()
        XCTAssertNil(engine.error); XCTAssertFalse(engine.isPreparing); XCTAssertEqual(engine.duration, 2, accuracy: 0.1)
        engine.seek(to: 0.5); engine.resume(); XCTAssertTrue(engine.isPlaying); XCTAssertEqual(engine.currentTrack?.url, opus)
        engine.pause(); engine.clearQueue()
    }
    @MainActor func testChangingTracksDuringOpusPreparationNeverRestoresStaleAudio() async throws {
        let root = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: root) }
        let opus = try await tone(root, name: "native.opus", codec: "libopus"), flac = try await tone(root, name: "next.flac", codec: "flac")
        let reader = AudioMetadataReader(paths: .init(root: root.appendingPathComponent("cache")))
        let first = try await reader.read(opus), next = try await reader.read(flac)
        let engine = AudioPlayerEngine(mediaCommandsEnabled: false)
        engine.prepare(first)
        let pending = Task { await engine.waitForPreparation() }; await Task.yield()
        engine.prepare(next); await pending.value
        XCTAssertEqual(engine.currentTrack?.id, next.id); XCTAssertNil(engine.error); XCTAssertFalse(engine.isPreparing)
        engine.clearQueue()
    }
}
