import XCTest
@testable import SwiftTuneCore

final class NutstoreSyncTests: XCTestCase {
    private func directory(_ name: String, in root: URL) throws -> URL {
        let url = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true); return url
    }
    private func source(in root: URL, filename: String = "source.flac", text: String = "synthetic audio", title: String = "歌名", artist: String = "歌手") throws -> Track {
        let folder = try directory("Source", in: root), url = folder.appendingPathComponent(filename)
        try Data(text.utf8).write(to: url)
        return Track(url: url, metadata: AudioMetadata(title: title, artist: artist))
    }
    private func settings(_ folder: URL, subfolders: Bool = false) -> AppSettings {
        var settings = AppSettings(); settings.nutstoreSyncFolder = folder.path
        settings.nutstoreSyncPreserveSubfolders = subfolders; return settings
    }
    private func assertNoTemporaryFiles(_ folder: URL, file: StaticString = #filePath, line: UInt = #line) throws {
        let items = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertFalse(items.contains { $0.hasPrefix(".swifttune-sync-") }, file: file, line: line)
    }
    func testLegacySettingsDecodePreservesExistingValues() throws {
        let json = Data(#"{"aiEnabled":true,"apiBaseURL":"https://proxy.example/v1","model":"custom-model","ytDLPPath":"/custom/yt-dlp","ffmpegPath":"/custom/ffmpeg","outputRoot":"/custom/music","outputFormat":"flac","maxConcurrentJobs":3}"#.utf8)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: json)
        XCTAssertFalse(decoded.autoSyncToNutstore); XCTAssertEqual(decoded.nutstoreSyncFolder, ""); XCTAssertFalse(decoded.nutstoreSyncPreserveSubfolders)
        XCTAssertTrue(decoded.aiEnabled); XCTAssertEqual(decoded.apiBaseURL, "https://proxy.example/v1"); XCTAssertEqual(decoded.model, "custom-model")
        XCTAssertEqual(decoded.outputFormat, .flac); XCTAssertEqual(decoded.outputRoot, "/custom/music"); XCTAssertEqual(decoded.maxConcurrentJobs, 3)
        XCTAssertEqual(decoded.ytDLPPath, "/custom/yt-dlp"); XCTAssertEqual(decoded.ffmpegPath, "/custom/ffmpeg")
    }
    func testPartialNullSettingsAndNewFieldsRoundtrip() throws {
        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"autoSyncToNutstore":null,"nutstoreSyncFolder":null}"#.utf8))
        XCTAssertEqual(decoded, AppSettings())
        var enabled = settings(URL(fileURLWithPath: "/tmp/synthetic-nutstore"), subfolders: true); enabled.autoSyncToNutstore = true
        XCTAssertEqual(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(enabled)), enabled)
    }
    func testDefaultDirectoryDetectionAndTildeExpansion() throws {
        let root = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: root) }
        let target = try directory("Nutstore Files/音乐", in: root), service = NutstoreSyncService(homeDirectory: root)
        XCTAssertEqual(try service.resolveDirectory(settings: .init()), LibraryFileIdentity.canonical(target))
        var explicit = AppSettings(); explicit.nutstoreSyncFolder = "~/Nutstore Files/音乐"
        XCTAssertEqual(try service.resolveDirectory(settings: explicit), LibraryFileIdentity.canonical(target))
    }
    func testFlatAudioAndSidecarCopyAreCompleteAndLeaveNoTemporaryFiles() throws {
        let root = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: root) }
        let target = try directory("Nutstore", in: root), track = try source(in: root)
        let lyric = track.url.deletingPathExtension().appendingPathExtension("lrc")
        try Data("[00:01]合成歌词".utf8).write(to: lyric)
        let result = try NutstoreSyncService().sync(track: track, settings: settings(target), playlistName: "不创建此目录")
        XCTAssertEqual(result.destinationURL.lastPathComponent, "歌手-歌名.flac")
        XCTAssertEqual(result.destinationURL.deletingLastPathComponent(), LibraryFileIdentity.canonical(target))
        XCTAssertEqual(try Data(contentsOf: result.destinationURL), try Data(contentsOf: track.url))
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(result.sidecarURL)), try Data(contentsOf: lyric))
        XCTAssertFalse(result.skippedDuplicate); XCTAssertFalse(result.skippedAlreadyInside); XCTAssertNil(result.sidecarWarning)
        XCTAssertTrue(FileManager.default.fileExists(atPath: track.url.path)); try assertNoTemporaryFiles(target)
    }
    func testPlaylistSubfolderAndSidecarNames() throws {
        let root = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: root) }
        let target = try directory("Nutstore", in: root), track = try source(in: root, filename: "original.MP3")
        try Data("lyrics".utf8).write(to: track.url.deletingPathExtension().appendingPathExtension("lrc"))
        let result = try NutstoreSyncService().sync(track: track, settings: settings(target, subfolders: true), playlistName: "1992 回忆")
        XCTAssertEqual(result.destinationURL.deletingLastPathComponent().lastPathComponent, "1992 回忆")
        XCTAssertEqual(result.destinationURL.lastPathComponent, "歌手-歌名.mp3")
        XCTAssertEqual(result.sidecarURL?.lastPathComponent, "歌手-歌名.lrc"); try assertNoTemporaryFiles(result.destinationURL.deletingLastPathComponent())
    }
    func testAlbumUsedWhenPlaylistNotProvided() throws {
        let root = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: root) }
        var track = try source(in: root); track.metadata.album = "本地专辑"
        let result = try NutstoreSyncService().sync(track: track, settings: settings(try directory("Nutstore", in: root), subfolders: true))
        XCTAssertEqual(result.destinationURL.deletingLastPathComponent().lastPathComponent, "本地专辑")
    }
    func testSafeNamesTitleOnlyAndFilenameFallback() throws {
        let root = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: root) }
        let target = try directory("Nutstore", in: root), service = NutstoreSyncService()
        let track = try source(in: root, title: "坏/歌:名", artist: "甲/乙")
        let result = try service.sync(track: track, settings: settings(target, subfolders: true), playlistName: "../../越界")
        XCTAssertEqual(result.destinationURL.lastPathComponent, "甲_乙-坏_歌_名.flac"); XCTAssertTrue(LibraryFileIdentity.contains(result.destinationURL, in: target))
        let titleOnly = try source(in: root, filename: "two.wav", title: "只有歌名", artist: "")
        XCTAssertEqual(try service.sync(track: titleOnly, settings: settings(target)).destinationURL.lastPathComponent, "只有歌名.wav")
        let fallback = try source(in: root, filename: "Original Name.aiff", title: "", artist: "")
        XCTAssertEqual(try service.sync(track: fallback, settings: settings(target)).destinationURL.lastPathComponent, "Original Name.aiff")
    }
    func testAlreadyInsideNestedFolderDoesNotCreateAnotherCopy() throws {
        let root = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: root) }
        let track = try source(in: root), target = track.url.deletingLastPathComponent()
        let result = try NutstoreSyncService().sync(track: track, settings: settings(target, subfolders: true), playlistName: "不要创建")
        XCTAssertTrue(result.skippedAlreadyInside); XCTAssertEqual(result.destinationURL, LibraryFileIdentity.canonical(track.url))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: target.path), ["source.flac"])
    }
    func testSourceSymlinkIntoTargetIsSkipped() throws {
        let root = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: root) }
        var track = try source(in: root), actual = track.url
        let link = root.appendingPathComponent("outside.flac"); try FileManager.default.createSymbolicLink(at: link, withDestinationURL: actual)
        track.url = link
        XCTAssertTrue(try NutstoreSyncService().sync(track: track, settings: settings(actual.deletingLastPathComponent())).skippedAlreadyInside)
    }
    func testTargetSymlinkResolvesToRealDirectory() throws {
        let root = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: root) }
        let track = try source(in: root), target = try directory("ActualTarget", in: root), link = root.appendingPathComponent("TargetLink")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        let result = try NutstoreSyncService().sync(track: track, settings: settings(link))
        XCTAssertEqual(result.destinationURL.deletingLastPathComponent(), LibraryFileIdentity.canonical(target))
        var inside = track; inside.url = result.destinationURL
        XCTAssertTrue(try NutstoreSyncService().sync(track: inside, settings: settings(link)).skippedAlreadyInside)
    }
    func testSiblingPathPrefixIsNotMistakenForInsideTarget() throws {
        let root = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: root) }
        let target = try directory("Music", in: root), sibling = try directory("Music2", in: root)
        let track = try source(in: sibling)
        XCTAssertFalse(try NutstoreSyncService().sync(track: track, settings: settings(target)).skippedAlreadyInside)
    }
    func testIdenticalContentFromAnotherFilenameIsSkipped() throws {
        let root = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: root) }
        let target = try directory("Nutstore", in: root), service = NutstoreSyncService()
        let first = try source(in: root), second = try source(in: root, filename: "second.flac")
        let a = try service.sync(track: first, settings: settings(target)), b = try service.sync(track: second, settings: settings(target))
        XCTAssertTrue(b.skippedDuplicate); XCTAssertEqual(a.destinationURL, b.destinationURL)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: target.path).count, 1)
    }
    func testEqualSizeDifferentContentGetsNumberedWithoutOverwriting() throws {
        let root = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: root) }
        let target = try directory("Nutstore", in: root), service = NutstoreSyncService()
        for (index, text) in ["AAAA", "BBBB", "CCCC"].enumerated() {
            let track = try source(in: root, filename: "\(index).flac", text: text)
            let result = try service.sync(track: track, settings: settings(target))
            XCTAssertEqual(result.destinationURL.lastPathComponent, "歌手-歌名" + (index == 0 ? "" : " (\(index + 1))") + ".flac")
            XCTAssertFalse(result.skippedDuplicate)
        }
        XCTAssertEqual(try String(contentsOf: target.appendingPathComponent("歌手-歌名.flac"), encoding: .utf8), "AAAA")
        XCTAssertEqual(try String(contentsOf: target.appendingPathComponent("歌手-歌名 (2).flac"), encoding: .utf8), "BBBB")
    }
    func testExistingNumberedDuplicateIsReused() throws {
        let root = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: root) }
        let target = try directory("Nutstore", in: root), track = try source(in: root, text: "same")
        try Data("different".utf8).write(to: target.appendingPathComponent("歌手-歌名.flac"))
        try Data("same".utf8).write(to: target.appendingPathComponent("歌手-歌名 (2).flac"))
        let result = try NutstoreSyncService().sync(track: track, settings: settings(target))
        XCTAssertTrue(result.skippedDuplicate); XCTAssertEqual(result.destinationURL.lastPathComponent, "歌手-歌名 (2).flac")
        try assertNoTemporaryFiles(target)
    }
    func testDuplicateAudioCanFillMissingSidecarWithoutReplacingExistingLyrics() throws {
        let root = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: root) }
        let target = try directory("Nutstore", in: root), track = try source(in: root), service = NutstoreSyncService()
        _ = try service.sync(track: track, settings: settings(target))
        let sidecar = track.url.deletingPathExtension().appendingPathExtension("lrc")
        try Data("first lyrics".utf8).write(to: sidecar)
        let result = try service.sync(track: track, settings: settings(target))
        XCTAssertTrue(result.skippedDuplicate)
        let copied = try XCTUnwrap(result.sidecarURL); XCTAssertEqual(try String(contentsOf: copied, encoding: .utf8), "first lyrics")
        try Data("new source lyrics".utf8).write(to: sidecar)
        _ = try service.sync(track: track, settings: settings(target))
        XCTAssertEqual(try String(contentsOf: copied, encoding: .utf8), "first lyrics")
    }
    func testMissingTargetFileTargetAndRelativePathProduceClearErrors() throws {
        let root = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: root) }
        let track = try source(in: root)
        for folder in [root.appendingPathComponent("missing"), track.url] {
            XCTAssertThrowsError(try NutstoreSyncService().sync(track: track, settings: settings(folder))) { error in
                XCTAssertTrue(error.localizedDescription.contains("坚果云音乐文件夹不存在"))
            }
        }
        var relative = AppSettings(); relative.nutstoreSyncFolder = "relative/path"
        XCTAssertThrowsError(try NutstoreSyncService().resolveDirectory(settings: relative))
    }
    func testUnwritableTargetProducesClearError() throws {
        let root = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: root) }
        let target = try directory("ReadOnly", in: root), track = try source(in: root)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: target.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: target.path) }
        XCTAssertThrowsError(try NutstoreSyncService().sync(track: track, settings: settings(target))) { error in
            XCTAssertTrue(error.localizedDescription.contains("不可写"))
        }
    }
    func testMissingSourceDoesNotCreateStagingFiles() throws {
        let root = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: root) }
        let target = try directory("Nutstore", in: root), track = try source(in: root)
        try FileManager.default.removeItem(at: track.url)
        XCTAssertThrowsError(try NutstoreSyncService().sync(track: track, settings: settings(target)))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: target.path).isEmpty)
    }
    func testSubfolderSymlinkCannotEscapeTarget() throws {
        let root = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: root) }
        let target = try directory("Nutstore", in: root), outside = try directory("Outside", in: root), track = try source(in: root)
        try FileManager.default.createSymbolicLink(at: target.appendingPathComponent("Playlist"), withDestinationURL: outside)
        XCTAssertThrowsError(try NutstoreSyncService().sync(track: track, settings: settings(target, subfolders: true), playlistName: "Playlist"))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: outside.path).isEmpty)
    }
    func testCleanupLeavesUnrelatedHiddenFilesAlone() throws {
        let root = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: root) }
        let target = try directory("Nutstore", in: root), track = try source(in: root), sentinel = target.appendingPathComponent(".swifttune-sync-user.tmp")
        try Data("keep".utf8).write(to: sentinel)
        _ = try NutstoreSyncService().sync(track: track, settings: settings(target))
        XCTAssertEqual(try String(contentsOf: sentinel, encoding: .utf8), "keep")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: target.path).count, 2)
    }
    func testConcurrentConflictsNeverClobberExistingFiles() async throws {
        let root = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: root) }
        let target = try directory("Nutstore", in: root), a = try source(in: root, filename: "a.flac", text: String(repeating: "A", count: 100_000))
        let b = try source(in: root, filename: "b.flac", text: String(repeating: "B", count: 100_000)), configuration = settings(target), service = NutstoreSyncService()
        async let first = Task.detached { try service.sync(track: a, settings: configuration) }.value
        async let second = Task.detached { try service.sync(track: b, settings: configuration) }.value
        let (left, right) = try await (first, second)
        XCTAssertNotEqual(left.destinationURL, right.destinationURL)
        XCTAssertEqual(try Data(contentsOf: left.destinationURL), try Data(contentsOf: a.url))
        XCTAssertEqual(try Data(contentsOf: right.destinationURL), try Data(contentsOf: b.url)); try assertNoTemporaryFiles(target)
    }
    func testCopyLinksMergeIndexedCopyWithoutLosingOriginalIdentity() throws {
        let original = Fixtures.track("Song"), copyURL = URL(fileURLWithPath: "/synthetic/Nutstore/artist-Song.flac")
        var copy = original; copy.id = UUID(); copy.url = copyURL
        let result = LibraryFileIdentity.recordCopy(copyURL, sourceID: original.id, in: [original, copy])
        XCTAssertEqual(result.tracks.count, 1); XCTAssertEqual(result.tracks[0].id, original.id)
        XCTAssertEqual(result.replacedIDs[copy.id], original.id)
        XCTAssertEqual(LibraryFileIdentity.matchingTrack(for: copyURL, in: result.tracks)?.id, original.id)
        XCTAssertEqual(try JSONDecoder().decode([Track].self, from: JSONEncoder().encode(result.tracks)), result.tracks)
    }
    func testLegacyTrackDecodesWithoutCopyLinks() throws {
        let track = Fixtures.track("old"), data = try JSONEncoder().encode(track)
        let decoded = try JSONDecoder().decode(Track.self, from: data)
        XCTAssertNil(decoded.syncedCopyURLs); XCTAssertEqual(track, decoded)
    }
    func testRescanBothRootsKeepsOneTrackAndOriginalID() async throws {
        let root = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: root) }
        let sourceFolder = try directory("Library", in: root), target = try directory("Nutstore", in: root), originalURL = sourceFolder.appendingPathComponent("original.flac")
        try Fixtures.flac.write(to: originalURL)
        let paths = AppPaths(root: root.appendingPathComponent("Cache")), original = try await AudioMetadataReader(paths: paths).read(originalURL)
        let synced = try NutstoreSyncService().sync(track: original, settings: settings(target))
        let linked = LibraryFileIdentity.recordCopy(synced.destinationURL, sourceID: original.id, in: [original]).tracks
        for folders in [[target, sourceFolder], [sourceFolder, target]] {
            let result = try await LibraryScanner(paths: paths).scan(roots: folders.map { LibraryRoot(url: $0) }, existing: linked)
            XCTAssertEqual(result.tracks.count, 1); XCTAssertEqual(result.tracks[0].id, original.id)
            XCTAssertEqual(LibraryFileIdentity.canonical(result.tracks[0].url), LibraryFileIdentity.canonical(originalURL))
        }
    }
    func testRescanCanUseSyncedCopyWhenOriginalIsMissing() async throws {
        let root = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: root) }
        let sourceFolder = try directory("Library", in: root), target = try directory("Nutstore", in: root), originalURL = sourceFolder.appendingPathComponent("original.flac")
        try Fixtures.flac.write(to: originalURL)
        let paths = AppPaths(root: root.appendingPathComponent("Cache")), original = try await AudioMetadataReader(paths: paths).read(originalURL)
        let synced = try NutstoreSyncService().sync(track: original, settings: settings(target))
        let linked = LibraryFileIdentity.recordCopy(synced.destinationURL, sourceID: original.id, in: [original]).tracks
        try FileManager.default.removeItem(at: sourceFolder)
        for folders in [[sourceFolder, target], [target, sourceFolder]] {
            let result = try await LibraryScanner(paths: paths).scan(roots: folders.map { LibraryRoot(url: $0) }, existing: linked)
            XCTAssertEqual(result.tracks.count, 1); XCTAssertEqual(result.tracks[0].id, original.id)
            XCTAssertEqual(LibraryFileIdentity.canonical(result.tracks[0].url), LibraryFileIdentity.canonical(synced.destinationURL))
        }
    }
}
