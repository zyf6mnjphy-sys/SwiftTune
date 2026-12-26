import XCTest
import AVFoundation
import AppKit
@testable import SwiftTuneCore

final class AudioIntegrationTests: XCTestCase {
    func makeTone(_ directory: URL, ext: String = "flac", cover: Bool = false) async throws -> URL {
        let binary = try XCTUnwrap(BinaryLocator.locate("ffmpeg"))
        let audio = directory.appendingPathComponent("tone.\(ext)")
        var args = ["-hide_banner", "-loglevel", "error", "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=48000:duration=2", "-metadata", "title=合成测试音", "-metadata", "artist=SwiftTune Tests", "-metadata", "album=测试专辑", "-metadata", "date=1992", "-metadata", "genre=Test"]
        if cover {
            let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 32, pixelsHigh: 32, bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            let art = directory.appendingPathComponent("cover.png"); try image.representation(using: .png, properties: [:])!.write(to: art)
            args = ["-hide_banner", "-loglevel", "error", "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=48000:duration=2", "-i", art.path, "-map", "0:a", "-map", "1:v", "-c:v", "png", "-disposition:v", "attached_pic", "-metadata", "title=合成测试音", "-metadata", "artist=SwiftTune Tests", "-metadata", "album=测试专辑", "-metadata", "date=1992"]
        }
        if ext == "flac" { args += ["-c:a", "flac", "-sample_fmt", "s32"] }
        if ext == "m4a" { args += ["-c:a", "alac"] }
        args += ["-y", audio.path]
        _ = try await ProcessRunner.run(executable: binary, arguments: args)
        return audio
    }
    func testRealFLACMetadataArtworkAndNativeDecoder() async throws {
        let dir = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: dir) }
        let url = try await makeTone(dir, cover: true)
        let parsed = try FLACMetadataParser.parse(url: url)
        XCTAssertEqual(parsed.sampleRate, 48000); XCTAssertEqual(parsed.bitDepth, 24); XCTAssertEqual(parsed.duration, 2, accuracy: 0.01)
        XCTAssertNotNil(parsed.artwork)
        let track = try await AudioMetadataReader(paths: .init(root: dir.appendingPathComponent("cache"))).read(url)
        XCTAssertEqual(track.metadata.title, "合成测试音"); XCTAssertEqual(track.metadata.artist, "SwiftTune Tests")
        XCTAssertEqual(track.metadata.year, 1992); XCTAssertNotNil(track.metadata.artworkPath)
        let file = try AVAudioFile(forReading: url)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 1024))
        try file.read(into: buffer); XCTAssertGreaterThan(buffer.frameLength, 0)
        let player = try AVAudioPlayer(contentsOf: url); XCTAssertTrue(player.prepareToPlay()); XCTAssertEqual(player.duration, 2, accuracy: 0.02)
    }
    func testRealSliceAACAndFLACWithCoverAndTags() async throws {
        let dir = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: dir) }
        let input = try await makeTone(dir, cover: true)
        let art = dir.appendingPathComponent("cover.png")
        for format in OutputFormat.allCases {
            let output = dir.appendingPathComponent("slice.\(format.rawValue)")
            let row = ImportTrack(title: "切片", artist: "测试歌手", year: 1992, genre: "流行", startSeconds: 0.25, endSeconds: 1.25)
            let args = try SliceCommand.arguments(input: input, output: output, track: row, album: "歌单", index: 2, format: format, artwork: art)
            _ = try await ProcessRunner.run(executable: XCTUnwrap(BinaryLocator.locate("ffmpeg")), arguments: args)
            let metadata = try await AudioMetadataReader(paths: .init(root: dir.appendingPathComponent("cache"))).read(output).metadata
            XCTAssertEqual(metadata.title, "切片"); XCTAssertEqual(metadata.artist, "测试歌手"); XCTAssertEqual(metadata.album, "歌单")
            XCTAssertEqual(metadata.duration, 1, accuracy: 0.05); XCTAssertNotNil(metadata.artworkPath)
            XCTAssertEqual(metadata.year, 1992); XCTAssertEqual(metadata.genre, "流行")
        }
    }
    func testRealScannerRecursionDedupAndStableIdentity() async throws {
        let dir = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: dir) }
        let nested = dir.appendingPathComponent("nested"); try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        _ = try await makeTone(nested)
        try Data("ignore".utf8).write(to: dir.appendingPathComponent("notes.txt"))
        let scanner = LibraryScanner(paths: .init(root: dir.appendingPathComponent("cache")))
        let result = try await scanner.scan(roots: [.init(url: dir), .init(url: nested)])
        XCTAssertEqual(result.tracks.count, 1); XCTAssertTrue(result.warnings.isEmpty)
        var edited = result.tracks[0]; edited.metadata.title = "手动更正"; edited.metadataEdited = true
        let again = try await scanner.scan(roots: [.init(url: dir)], existing: [edited])
        XCTAssertEqual(again.tracks[0].id, edited.id); XCTAssertEqual(again.tracks[0].metadata.title, "手动更正")
    }
    @MainActor func testRealNativeFLACPlaybackSeekAndTimer() async throws {
        let dir = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: dir) }
        let url = try await makeTone(dir)
        let track = try await AudioMetadataReader(paths: .init(root: dir.appendingPathComponent("cache"))).read(url)
        let engine = AudioPlayerEngine(mediaCommandsEnabled: false); engine.muted = true; engine.play([track])
        XCTAssertNil(engine.error); XCTAssertTrue(engine.isPlaying)
        try await Task.sleep(for: .milliseconds(250)); XCTAssertGreaterThan(engine.currentTime, 0)
        engine.seek(to: 1); XCTAssertEqual(engine.currentTime, 1, accuracy: 0.03)
        engine.pause(); XCTAssertFalse(engine.isPlaying)
    }
    func testRealALACDetectedLosslessAndPlayable() async throws {
        let dir = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: dir) }
        let url = try await makeTone(dir, ext: "m4a")
        let track = try await AudioMetadataReader(paths: .init(root: dir.appendingPathComponent("cache"))).read(url)
        XCTAssertTrue(track.isLossless); XCTAssertGreaterThan(track.metadata.bitDepth, 0)
        XCTAssertEqual(track.metadata.title, "合成测试音")
        XCTAssertTrue(try AVAudioPlayer(contentsOf: url).prepareToPlay())
    }
    @MainActor func testConcurrentAcquisitionReusesSourceAndAtomicallyFinishes() async throws {
        let dir = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: dir) }
        let input = try await makeTone(dir), counter = dir.appendingPathComponent("invocations.txt")
        let downloader = dir.appendingPathComponent("fixture-downloader")
        func quote(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\"'\"'") + "'" }
        // Substitute only the public transport with a synthetic local fixture. The worker pool,
        // progress pipes, session cache, real ffmpeg and atomic output path run unchanged.
        let script = """
        #!/bin/sh
        set -eu
        output=''
        while [ "$#" -gt 0 ]; do
          if [ "$1" = '-o' ]; then shift; output="$1"; fi
          shift
        done
        output=$(printf '%s' "$output" | /usr/bin/sed 's/%(ext)s/flac/g')
        printf 'download\\n' >> \(quote(counter.path))
        /bin/sleep 0.1
        printf '[download] 50.0%%\\n' >&2
        /bin/cp \(quote(input.path)) "$output"
        printf '%s\\n' "$output"
        """
        try Data(script.utf8).write(to: downloader)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: downloader.path)
        let paths = AppPaths(root: dir.appendingPathComponent("App"))
        var settings = AppSettings(); settings.ytDLPPath = downloader.path; settings.maxConcurrentJobs = 2
        settings.outputRoot = dir.appendingPathComponent("Output").path
        let video = VideoInfo(title: "缓存验证", duration: 2, sourceURL: URL(string: "https://www.bilibili.com/video/BV1234567890"))
        let imported = ImportSession(video: video, tracks: [
            .init(title: "切片一", artist: "测试", startSeconds: 0, endSeconds: 1),
            .init(title: "切片二", artist: "测试", startSeconds: 0.5, endSeconds: 1.5)
        ])
        let manager = DownloadManager(paths: paths)
        var outputs: [URL] = []
        manager.start(session: imported, settings: settings) { _, url in outputs.append(url) }
        let deadline = Date().addingTimeInterval(8)
        while manager.isRunning && Date() < deadline { try await Task.sleep(for: .milliseconds(10)) }
        if manager.isRunning { manager.cancel(); XCTFail("Worker pool did not complete"); return }
        XCTAssertEqual(outputs.count, 2, manager.jobs.map(\.detail).joined(separator: "\n"))
        XCTAssertTrue(manager.jobs.allSatisfy { $0.state == .completed })
        XCTAssertEqual(try String(contentsOf: counter, encoding: .utf8).split(separator: "\n").count, 1)
        let fresh = AudioAcquisition(paths: paths)
        _ = try await fresh.audio(source: video.sourceURL!, sessionID: imported.id, settings: settings, progress: { _ in })
        XCTAssertEqual(try String(contentsOf: counter, encoding: .utf8).split(separator: "\n").count, 1)
        for url in outputs {
            let metadata = try await AudioMetadataReader(paths: paths).read(url).metadata
            XCTAssertEqual(metadata.duration, 1, accuracy: 0.05)
            XCTAssertFalse(url.lastPathComponent.hasPrefix("."))
        }
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent("Output/缓存验证").path)
        XCTAssertEqual(files.count, 2); XCTAssertFalse(files.contains { $0.hasPrefix(".") })
    }
}
