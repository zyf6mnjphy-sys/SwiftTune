import Foundation

public struct ScanResult: Sendable {
    public var tracks: [Track]
    public var warnings: [String]
}
public struct LibraryScanner {
    public static let supportedExtensions: Set<String> = ["flac", "m4a", "mp3", "wav", "alac", "aac", "aiff", "aif", "opus", "ogg"]
    public let reader: AudioMetadataReader
    public init(paths: AppPaths = .init()) { reader = AudioMetadataReader(paths: paths) }
    public func scan(roots: [LibraryRoot], existing: [Track] = [],
                     progress: @escaping @Sendable (Int, String) -> Void = { _, _ in }) async throws -> ScanResult {
        var previous = Dictionary(existing.map { (LibraryFileIdentity.canonical($0.url).path, $0) }, uniquingKeysWith: { a, _ in a })
        for track in existing {
            for alias in track.syncedCopyURLs ?? [] where previous[LibraryFileIdentity.canonical(alias).path] == nil {
                previous[LibraryFileIdentity.canonical(alias).path] = track
            }
        }
        var found: [String: Track] = [:], warnings: [String] = []
        for root in roots {
            try Task.checkCancellation()
            let url = root.resolvedURL(), scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
                warnings.append("文件夹暂不可用：\(url.lastPathComponent)")
                for track in existing where LibraryFileIdentity.contains(track.url, in: url) && !found.values.contains(where: { $0.id == track.id }) {
                    found[LibraryFileIdentity.canonical(track.url).path] = track
                }
                continue
            }
            var rootHadError = false
            guard let enumerator = FileManager.default.enumerator(at: url,
                includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants], errorHandler: { failed, error in
                    warnings.append("\(failed.lastPathComponent)：\(error.localizedDescription)"); rootHadError = true; return true
                }) else { continue }
            while let file = enumerator.nextObject() as? URL {
                try Task.checkCancellation()
                guard Self.supportedExtensions.contains(file.pathExtension.lowercased()),
                      let properties = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]),
                      properties.isRegularFile == true else { continue }
                let path = LibraryFileIdentity.canonical(file).path
                guard found[path] == nil else { continue }
                let old = previous[path]
                if let old, LibraryFileIdentity.canonical(old.url).path != path {
                    if FileManager.default.fileExists(atPath: old.url.path) { continue }
                    if found.values.contains(where: { $0.id == old.id && FileManager.default.fileExists(atPath: $0.url.path) }) { continue }
                }
                if let old, LibraryFileIdentity.canonical(old.url).path == path,
                   old.modifiedAt == properties.contentModificationDate, old.fileSize == Int64(properties.fileSize ?? 0) {
                    found[path] = old.resolvingMissingFormat()
                } else {
                    do {
                        var track = try await reader.read(file)
                        if let old {
                            track.id = old.id; track.addedAt = old.addedAt; track.metadataEdited = old.metadataEdited
                            track.syncedCopyURLs = old.syncedCopyURLs
                            if LibraryFileIdentity.canonical(old.url).path != path {
                                track.syncedCopyURLs = ((old.syncedCopyURLs ?? []) + [old.url]).filter { LibraryFileIdentity.canonical($0).path != path }
                            }
                            if old.metadataEdited { track.metadata.preserveEditorialFields(from: old.metadata) }
                            else {
                                if track.metadata.artworkPath == nil { track.metadata.artworkPath = old.metadata.artworkPath }
                                if track.metadata.embeddedLyrics == nil { track.metadata.embeddedLyrics = old.metadata.embeddedLyrics }
                            }
                            if LibraryFileIdentity.canonical(old.url).path == path, track.metadata.codec == old.metadata.codec {
                                track.metadata.sourceCodec = old.metadata.sourceCodec; track.metadata.sourceBitrate = old.metadata.sourceBitrate
                            }
                        }
                        found = found.filter { $0.value.id != track.id }; found[path] = track
                    } catch is CancellationError { throw CancellationError() }
                    catch { warnings.append("\(file.lastPathComponent)：\(error.localizedDescription)"); found[path] = previous[path] }
                }
                progress(found.count, file.lastPathComponent)
            }
            if rootHadError {
                for track in existing where LibraryFileIdentity.contains(track.url, in: url) && !found.values.contains(where: { $0.id == track.id }) {
                    found[LibraryFileIdentity.canonical(track.url).path] = track
                }
            }
        }
        return ScanResult(tracks: found.values.sorted { $0.metadata.title.localizedStandardCompare($1.metadata.title) == .orderedAscending }, warnings: warnings)
    }
}
