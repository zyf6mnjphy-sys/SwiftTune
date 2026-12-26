import Foundation
import Darwin

public struct NutstoreSyncResult: Equatable, Sendable {
    public var destinationURL: URL
    public var skippedAlreadyInside = false
    public var skippedDuplicate = false
    public var sidecarURL: URL?
    public var sidecarWarning: String?
}

/// Stateless local copying. Call from a background worker; it never contacts Nutstore's cloud API.
public struct NutstoreSyncService: Sendable {
    public let homeDirectory: URL
    public init(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) { self.homeDirectory = homeDirectory }
    public var defaultDirectory: URL { homeDirectory.appendingPathComponent("Nutstore Files/音乐", isDirectory: true) }

    public func resolveDirectory(settings: AppSettings) throws -> URL {
        let value = settings.nutstoreSyncFolder.trimmingCharacters(in: .whitespacesAndNewlines)
        let url: URL
        if value.isEmpty { url = defaultDirectory }
        else if value == "~" { url = homeDirectory }
        else if value.hasPrefix("~/") { url = homeDirectory.appendingPathComponent(String(value.dropFirst(2)), isDirectory: true) }
        else {
            guard (value as NSString).isAbsolutePath else { throw SwiftTuneError.message("坚果云音乐文件夹路径无效，请选择完整目录。") }
            url = URL(fileURLWithPath: value, isDirectory: true)
        }
        let resolved = LibraryFileIdentity.canonical(url)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: resolved.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw SwiftTuneError.message("坚果云音乐文件夹不存在，请在设置中选择已存在的文件夹。")
        }
        guard FileManager.default.isWritableFile(atPath: resolved.path) else {
            throw SwiftTuneError.message("坚果云音乐文件夹不可写，请检查文件夹权限或重新选择目录。")
        }
        return resolved
    }

    public func sync(track: Track, settings: AppSettings, playlistName: String? = nil) throws -> NutstoreSyncResult {
        let target = try resolveDirectory(settings: settings)
        let source = LibraryFileIdentity.canonical(track.url)
        guard source.isFileURL, (try? source.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
            throw SwiftTuneError.message("原音频文件不存在或不是普通文件，无法同步到坚果云。")
        }
        if LibraryFileIdentity.contains(source, in: target) {
            return NutstoreSyncResult(destinationURL: source, skippedAlreadyInside: true)
        }
        do {
            var directory = target
            let group = (playlistName?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
                ?? track.metadata.album.trimmingCharacters(in: .whitespacesAndNewlines)
            if settings.nutstoreSyncPreserveSubfolders && !group.isEmpty {
                directory = target.appendingPathComponent(SafeFilename.sanitize(group), isDirectory: true)
                guard LibraryFileIdentity.contains(directory, in: target) else {
                    throw SwiftTuneError.message("歌单子目录指向坚果云目录之外，请使用真实子文件夹。")
                }
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                directory = LibraryFileIdentity.canonical(directory)
            }
            guard FileManager.default.isWritableFile(atPath: directory.path) else {
                throw SwiftTuneError.message("坚果云目标子目录不可写，请检查文件夹权限。")
            }
            let title = track.metadata.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let artist = track.metadata.artist.trimmingCharacters(in: .whitespacesAndNewlines)
            let label = title.isEmpty ? source.deletingPathExtension().lastPathComponent : title
            let stem = SafeFilename.sanitize(artist.isEmpty ? label : artist + "-" + label)
            let ext = source.pathExtension.lowercased()
            let staged = try stage(source, in: directory)
            defer { try? FileManager.default.removeItem(at: staged) }
            for number in 1...10_000 {
                let name = stem + (number == 1 ? "" : " (\(number))") + (ext.isEmpty ? "" : "." + ext)
                let destination = directory.appendingPathComponent(name)
                if itemExists(destination) {
                    if (try? Self.filesMatch(staged, destination)) == true {
                        return withSidecar(NutstoreSyncResult(destinationURL: destination, skippedDuplicate: true), source: track.url)
                    }
                    continue
                }
                do {
                    // Unlike FileManager.moveItem's check-then-rename, RENAME_EXCL also protects
                    // files that appear concurrently (including writes from the Nutstore client).
                    try moveExclusively(staged, to: destination)
                    return withSidecar(NutstoreSyncResult(destinationURL: destination), source: track.url)
                } catch {
                    if itemExists(destination) {
                        if (try? Self.filesMatch(staged, destination)) == true {
                            return withSidecar(NutstoreSyncResult(destinationURL: destination, skippedDuplicate: true), source: track.url)
                        }
                        continue
                    }
                    throw error
                }
            }
            throw SwiftTuneError.message("坚果云中同名文件过多，请修改歌曲名后重试。")
        } catch let error as SwiftTuneError { throw error }
        catch { throw SwiftTuneError.message("同步到坚果云失败：\(error.localizedDescription)") }
    }

    /// Bounded reads keep lossless files from being loaded wholesale into memory.
    public static func filesMatch(_ first: URL, _ second: URL) throws -> Bool {
        let a = try first.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        let b = try second.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard a.isRegularFile == true, b.isRegularFile == true, a.fileSize == b.fileSize else { return false }
        let left = try FileHandle(forReadingFrom: first), right = try FileHandle(forReadingFrom: second)
        defer { try? left.close(); try? right.close() }
        while true {
            let x = try left.read(upToCount: 1_048_576) ?? Data(), y = try right.read(upToCount: 1_048_576) ?? Data()
            if x != y { return false }
            if x.isEmpty { return true }
        }
    }
    private func stage(_ source: URL, in directory: URL) throws -> URL {
        let temp = directory.appendingPathComponent(".swifttune-sync-\(UUID().uuidString).tmp")
        do { try FileManager.default.copyItem(at: source, to: temp); return temp }
        catch { try? FileManager.default.removeItem(at: temp); throw error }
    }
    private func itemExists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path) || (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil
    }
    private func moveExclusively(_ source: URL, to destination: URL) throws {
        let status = source.withUnsafeFileSystemRepresentation { from in
            destination.withUnsafeFileSystemRepresentation { to in
                guard let from, let to else { errno = EINVAL; return Int32(-1) }
                return renamex_np(from, to, UInt32(RENAME_EXCL))
            }
        }
        if status != 0 {
            if errno == ENOTSUP { throw SwiftTuneError.message("目标文件系统不支持防覆盖的原子同步，请选择本机音乐文件夹。") }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
    private func withSidecar(_ input: NutstoreSyncResult, source: URL) -> NutstoreSyncResult {
        var result = input
        let candidates = [source.deletingPathExtension().appendingPathExtension("lrc"),
                          LibraryFileIdentity.canonical(source).deletingPathExtension().appendingPathExtension("lrc")]
        guard let sidecar = candidates.first(where: { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }) else { return result }
        let destination = result.destinationURL.deletingPathExtension().appendingPathExtension("lrc")
        if itemExists(destination) { result.sidecarURL = destination; return result }
        do {
            let staged = try stage(LibraryFileIdentity.canonical(sidecar), in: destination.deletingLastPathComponent())
            defer { try? FileManager.default.removeItem(at: staged) }
            do { try moveExclusively(staged, to: destination) }
            catch { if !itemExists(destination) { throw error } }
            result.sidecarURL = destination
        } catch { result.sidecarWarning = "音频已同步，但歌词未能复制：\(error.localizedDescription)" }
        return result
    }
}

public struct SyncedCopyMerge: Sendable {
    public var tracks: [Track]
    public var replacedIDs: [UUID: UUID]
}

public enum LibraryFileIdentity {
    public static func canonical(_ url: URL) -> URL { url.standardizedFileURL.resolvingSymlinksInPath() }
    public static func contains(_ file: URL, in directory: URL) -> Bool {
        let path = canonical(file).path, root = canonical(directory).path
        return path == root || path.hasPrefix(root == "/" ? "/" : root + "/")
    }
    public static func matchingTrack(for url: URL, in tracks: [Track]) -> Track? {
        let url = canonical(url)
        return tracks.first { canonical($0.url) == url } ?? tracks.first { ($0.syncedCopyURLs ?? []).contains { canonical($0) == url } }
    }
    /// Called only after byte-identical sync/duplicate confirmation. Keep original IDs and metadata.
    public static func recordCopy(_ copy: URL, sourceID: UUID, in tracks: [Track]) -> SyncedCopyMerge {
        guard var source = tracks.first(where: { $0.id == sourceID }) else { return SyncedCopyMerge(tracks: tracks, replacedIDs: [:]) }
        let copy = canonical(copy)
        guard canonical(source.url) != copy else { return SyncedCopyMerge(tracks: tracks, replacedIDs: [:]) }
        let duplicates = tracks.filter { $0.id != sourceID && canonical($0.url) == copy }
        var aliases = (source.syncedCopyURLs ?? []) + [copy] + duplicates.flatMap { $0.syncedCopyURLs ?? [] }
        var seen: Set<URL> = [canonical(source.url)]
        aliases = aliases.map(canonical).filter { seen.insert($0).inserted }
        source.syncedCopyURLs = aliases
        let replaced = Dictionary(uniqueKeysWithValues: duplicates.map { ($0.id, sourceID) })
        return SyncedCopyMerge(tracks: tracks.compactMap { track in
            if replaced[track.id] != nil { return nil }
            return track.id == sourceID ? source : track
        }, replacedIDs: replaced)
    }
}
