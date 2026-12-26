import Foundation
import Darwin

public struct QualityReplacementResult: Sendable {
    public var track: Track
    public var trashedURL: URL?
    public var syncResult: NutstoreSyncResult?
    public var warning: String?
}
public typealias AudioTrashHandler = @Sendable (URL) throws -> URL?

public enum QualityReplacementCommand {
    public static func outputExtension(metadata: AudioMetadata, preference: OutputFormat) -> String {
        let codec = (metadata.codec ?? "").lowercased()
        if AudioQuality.isLosslessCodec(codec) { return "flac" }
        if codec.contains("opus") { return "opus" }
        if codec.contains("vorbis") { return "ogg" }
        if codec.contains("mp3") { return "mp3" }
        return "m4a"
    }
    public static func arguments(input: URL, output: URL, original: Track, candidate: AudioMetadata, artwork: URL?, pictureMetadata: URL? = nil) -> [String] {
        var args = ["-hide_banner", "-nostdin", "-y", "-i", input.path]
        let ext = output.pathExtension.lowercased(), ogg = ["opus", "ogg"].contains(ext), flac = ext == "flac"
        if ogg, let pictureMetadata { args += ["-f", "ffmetadata", "-i", pictureMetadata.path] }
        else if !ogg, let artwork { args += ["-i", artwork.path] }
        args += ["-map", "0:a:0", "-map_metadata", ogg && pictureMetadata != nil ? "1" : "-1"]
        if artwork != nil && !ogg {
            args += ["-map", "1:v:0", "-c:v", flac ? "png" : "mjpeg", "-disposition:v:0", "attached_pic",
                     "-metadata:s:v:0", "title=Album cover", "-metadata:s:v:0", "comment=Cover (front)"]
            if !flac { args += ["-pix_fmt", "yuvj420p"] }
        } else { args += ["-vn"] }
        if flac { args += ["-c:a", "flac"] }
        else if ogg || ext == "mp3" || (candidate.codec ?? "").lowercased().hasPrefix("aac") { args += ["-c:a", "copy"] }
        else { args += ["-c:a", "aac", "-b:a", "320k"] }
        if ext == "m4a" { args += ["-movflags", "+faststart"] }
        if ext == "mp3" { args += ["-id3v2_version", "3"] }
        let metadata = original.metadata
        let tags = [("title", metadata.title), ("artist", metadata.artist), ("album", metadata.album),
                    ("date", metadata.year.map(String.init) ?? ""), ("genre", metadata.genre), ("lyrics", metadata.embeddedLyrics ?? "")]
        for (key, value) in tags where !value.isEmpty { args += ["-metadata", "\(key)=\(value)"] }
        args += ["-progress", "pipe:2", "-nostats", output.path]
        return args
    }
    /// Ogg stores cover art in a Vorbis picture comment, not a second video stream.
    public static func pictureMetadata(_ data: Data) -> String {
        func be(_ value: UInt32) -> Data { Data((0..<4).reversed().map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }) }
        let mime = Data((data.starts(with: [137, 80, 78, 71]) ? "image/png" : "image/jpeg").utf8)
        let block = be(3) + be(UInt32(mime.count)) + mime + be(0) + be(0) + be(0) + be(0) + be(0) + be(UInt32(data.count)) + data
        return ";FFMETADATA1\nMETADATA_BLOCK_PICTURE=" + block.base64EncodedString() + "\n"
    }
}

public extension QualityUpgradeService {
    func replaceTrackAudio(original: Track, candidate: QualityCandidate, settings: AppSettings,
                           trash: @escaping AudioTrashHandler = { try QualityUpgradeService.moveToTrash($0) },
                           progress: @escaping @Sendable (String) -> Void = { _ in }) async throws -> QualityReplacementResult {
        guard let preview = candidate.preview else { throw SwiftTuneError.message("请先下载并试听候选版本。") }
        let source = LibraryFileIdentity.canonical(original.url)
        let snapshot = try AudioFileSnapshot(source)
        let directory = source.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath: directory.path) else { throw SwiftTuneError.message("原歌曲文件夹不可写，无法安全替换。") }
        let ext = QualityReplacementCommand.outputExtension(metadata: preview.metadata, preference: settings.outputFormat)
        let stage = directory.appendingPathComponent(".swifttune-upgrade-\(UUID().uuidString).\(ext)")
        // Once commit starts it owns the staged file, which may briefly contain the old audio.
        var stageOwnedByCommit = false
        defer { if !stageOwnedByCommit { try? FileManager.default.removeItem(at: stage) } }
        var original = original
        var artwork = original.metadata.artworkPath.map { URL(fileURLWithPath: $0) }.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
        if artwork == nil {
            if let path = try? await AudioMetadataReader(paths: paths).read(source).metadata.artworkPath { artwork = URL(fileURLWithPath: path) }
        }
        original.metadata.artworkPath = artwork?.path
        var pictureMetadata: URL?
        if ["opus", "ogg"].contains(ext), let artwork {
            let data = try Data(contentsOf: artwork)
            guard data.count <= FLACMetadataParser.maximumMetadataBytes else { throw SwiftTuneError.message("封面过大，原音频未改动。") }
            let file = directory.appendingPathComponent(".swifttune-cover-\(UUID().uuidString).ffmetadata")
            try QualityReplacementCommand.pictureMetadata(data).write(to: file, atomically: true, encoding: .utf8); pictureMetadata = file
        }
        defer { if let pictureMetadata { try? FileManager.default.removeItem(at: pictureMetadata) } }
        let ffmpeg = try BinaryLocator.require("ffmpeg", override: settings.ffmpegPath)
        _ = try await ProcessRunner.run(executable: ffmpeg, arguments: QualityReplacementCommand.arguments(
            input: candidate.downloadedURL ?? preview.url, output: stage, original: original, candidate: preview.metadata, artwork: artwork, pictureMetadata: pictureMetadata), timeout: 180, progress: progress)
        var encoded = try await AudioMetadataReader(paths: paths).read(stage)
        guard encoded.metadata.duration > 0, abs(encoded.metadata.duration - preview.metadata.duration) < 2 else { throw SwiftTuneError.message("新音频时长校验失败，原文件未改动。") }
        encoded.metadata.preserveEditorialFields(from: original.metadata)
        if !AudioQuality.isLosslessCodec(preview.metadata.codec ?? ""), AudioQuality.isLosslessCodec(encoded.metadata.codec ?? "") {
            encoded.metadata.sourceCodec = preview.metadata.codec; encoded.metadata.sourceBitrate = preview.metadata.bitrate
        }
        try Task.checkCancellation()
        guard try AudioFileSnapshot(source) == snapshot else { throw SwiftTuneError.message("原音频在试听期间发生变化，请重新打开后替换。") }
        stageOwnedByCommit = true
        // This synchronous transaction has no suspension/cancellation point after publishing.
        var result = try commitReplacement(original: original, staged: encoded, trash: trash)
        if settings.autoSyncToNutstore {
            do {
                let sync = try NutstoreSyncService().sync(track: result.track, settings: settings)
                result.syncResult = sync
                if !sync.skippedAlreadyInside {
                    result.track.syncedCopyURLs = Array(Set((result.track.syncedCopyURLs ?? []) + [sync.destinationURL]))
                }
                result.warning = sync.sidecarWarning
            } catch { result.warning = "歌曲已替换，但坚果云同步未完成：\(error.localizedDescription)" }
        }
        return result
    }

    /// Publishes a validated same-directory staging file. Never deletes the original audio.
    /// A mock Trash handler allows the complete transaction and rollback to be tested safely.
    func commitReplacement(original: Track, staged: Track,
                           trash: AudioTrashHandler = { try QualityUpgradeService.moveToTrash($0) }) throws -> QualityReplacementResult {
        let fm = FileManager.default, source = LibraryFileIdentity.canonical(original.url), stage = staged.url.standardizedFileURL
        let directory = source.deletingLastPathComponent()
        guard stage != source, stage.deletingLastPathComponent() == directory,
              stage.lastPathComponent.hasPrefix(".swifttune-upgrade-"),
              (try? stage.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
            throw SwiftTuneError.message("替换暂存文件无效，原文件未改动。")
        }
        // The caller transfers ownership of generated bytes, never of the original bytes.
        var stageContainsOriginal = false
        defer { if !stageContainsOriginal { try? fm.removeItem(at: stage) } }
        let stem = SafeFilename.sanitize(source.deletingPathExtension().lastPathComponent)
        let ext = stage.pathExtension.lowercased()
        var destination = directory.appendingPathComponent(stem).appendingPathExtension(ext)
        var number = 1
        while itemExists(destination) && LibraryFileIdentity.canonical(destination) != source {
            number += 1
            guard number <= 10_000 else { throw SwiftTuneError.message("同名版本过多，请先整理文件名。") }
            destination = directory.appendingPathComponent(stem + " (\(number))").appendingPathExtension(ext)
        }
        let samePath = destination == source
        let sidecars = [original.url.deletingPathExtension().appendingPathExtension("lrc"), original.url.appendingPathExtension("lrc"),
                        source.deletingPathExtension().appendingPathExtension("lrc"), source.appendingPathExtension("lrc")]
        let oldLyrics = sidecars.first { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
        let newLyrics = destination.deletingPathExtension().appendingPathExtension("lrc")
        // Disambiguation must not pair a different song's lyrics with this new version.
        if let oldLyrics, oldLyrics != newLyrics, itemExists(newLyrics), (try? NutstoreSyncService.filesMatch(oldLyrics, newLyrics)) != true {
            throw SwiftTuneError.message("目标版本旁已有不同歌词，请先重命名该 .lrc 文件后重试。")
        }
        var copiedLyrics: URL?
        let backupDirectory = directory.appendingPathComponent(".swifttune-original-" + UUID().uuidString, isDirectory: true)
        let backup = backupDirectory.appendingPathComponent(source.lastPathComponent)
        var trashed: URL?
        do {
            if let oldLyrics, oldLyrics != newLyrics, !itemExists(newLyrics) {
                let temp = directory.appendingPathComponent(".swifttune-lyrics-" + UUID().uuidString)
                defer { try? fm.removeItem(at: temp) }
                try fm.copyItem(at: oldLyrics, to: temp); try atomicRename(temp, to: newLyrics, flags: UInt32(RENAME_EXCL)); copiedLyrics = newLyrics
            }
            if samePath {
                try fm.createDirectory(at: backupDirectory, withIntermediateDirectories: false)
                try atomicRename(stage, to: source, flags: UInt32(RENAME_SWAP)); stageContainsOriginal = true
                do {
                    try atomicRename(stage, to: backup, flags: UInt32(RENAME_EXCL))
                    trashed = try trash(backup)
                    stageContainsOriginal = false
                    try? fm.removeItem(at: backupDirectory)
                } catch {
                    // Roll back to exactly the old bytes if Trash is unavailable.
                    if itemExists(backup) { try atomicRename(backup, to: stage, flags: UInt32(RENAME_EXCL)) }
                    try atomicRename(stage, to: source, flags: UInt32(RENAME_SWAP)); stageContainsOriginal = false
                    throw error
                }
            } else {
                try atomicRename(stage, to: destination, flags: UInt32(RENAME_EXCL))
                do { trashed = try trash(source) }
                catch { try? fm.removeItem(at: destination); throw error }
            }
        } catch {
            if !stageContainsOriginal {
                if let copiedLyrics { try? fm.removeItem(at: copiedLyrics) }
                try? fm.removeItem(at: backupDirectory)
                throw SwiftTuneError.message("替换未完成，原音频已保留：\(error.localizedDescription)")
            }
            // Do not clean a stage/backup that holds original bytes after an unexpected disk failure.
            throw SwiftTuneError.message("文件系统无法回退；原音频保存在 \(itemExists(backup) ? backup.path : stage.path)。\(error.localizedDescription)")
        }
        var updated = staged
        updated.id = original.id; updated.url = destination; updated.addedAt = original.addedAt
        updated.metadataEdited = true; updated.syncedCopyURLs = original.syncedCopyURLs
        updated.metadata.preserveEditorialFields(from: original.metadata)
        return QualityReplacementResult(track: updated, trashedURL: trashed)
    }
    static func moveToTrash(_ url: URL) throws -> URL? {
        var result: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &result)
        return result as URL?
    }
}

private struct AudioFileSnapshot: Equatable {
    let size: UInt64
    let modified: Date
    let inode: UInt64
    init(_ url: URL) throws {
        let values = try FileManager.default.attributesOfItem(atPath: url.path)
        guard values[.type] as? FileAttributeType == .typeRegular else { throw SwiftTuneError.message("原音频不存在或不是普通文件。") }
        size = (values[.size] as? NSNumber)?.uint64Value ?? 0
        modified = values[.modificationDate] as? Date ?? .distantPast
        inode = (values[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
    }
}
private func itemExists(_ url: URL) -> Bool {
    FileManager.default.fileExists(atPath: url.path) || (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil
}
private func atomicRename(_ from: URL, to: URL, flags: UInt32) throws {
    let result = from.withUnsafeFileSystemRepresentation { source in
        to.withUnsafeFileSystemRepresentation { destination in
            guard let source, let destination else { errno = EINVAL; return Int32(-1) }
            return renamex_np(source, destination, flags)
        }
    }
    if result != 0 { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
}
public extension AudioMetadata {
    mutating func preserveEditorialFields(from original: AudioMetadata) {
        title = original.title; artist = original.artist; album = original.album; year = original.year; genre = original.genre
        embeddedLyrics = original.embeddedLyrics ?? embeddedLyrics; artworkPath = original.artworkPath ?? artworkPath; storeURL = original.storeURL
    }
}
