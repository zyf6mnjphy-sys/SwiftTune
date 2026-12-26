import Foundation

public struct AudioMetadata: Codable, Equatable, Sendable {
    public var title = ""
    public var artist = ""
    public var album = ""
    public var year: Int?
    public var genre = ""
    public var duration: Double = 0
    public var sampleRate: Int = 0
    public var bitDepth: Int = 0
    public var channels: Int = 0
    public var bitrate: Int = 0
    /// Verified container when the filename has the wrong extension.
    public var container: String?
    public var codec: String?
    /// A lossless container cannot restore detail lost in its source. Keep that provenance.
    public var sourceCodec: String?
    public var sourceBitrate: Int?
    public var embeddedLyrics: String?
    public var artworkPath: String?
    public var storeURL: URL?
    public init(title: String = "", artist: String = "", album: String = "") {
        self.title = title; self.artist = artist; self.album = album
    }
}

public struct Track: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var url: URL
    public var metadata: AudioMetadata
    public var fileSize: Int64
    public var modifiedAt: Date
    public var addedAt: Date
    public var metadataEdited: Bool
    /// Known copies created by SwiftTune; optional for libraries saved before sync support.
    public var syncedCopyURLs: [URL]?
    public init(id: UUID = UUID(), url: URL, metadata: AudioMetadata = .init(), fileSize: Int64 = 0,
                modifiedAt: Date = .distantPast, addedAt: Date = Date(), metadataEdited: Bool = false) {
        self.id = id; self.url = url; self.metadata = metadata; self.fileSize = fileSize
        self.modifiedAt = modifiedAt; self.addedAt = addedAt; self.metadataEdited = metadataEdited
    }
    public var format: String { metadata.container ?? url.pathExtension.uppercased() }
    public var isLossless: Bool {
        if let codec = metadata.sourceCodec, !AudioQuality.isLosslessCodec(codec) { return false }
        if let codec = metadata.codec { return AudioQuality.isLosslessCodec(codec) }
        return ["flac", "alac", "wav", "aiff", "aif"].contains(url.pathExtension.lowercased()) ||
        (url.pathExtension.lowercased() == "m4a" && metadata.bitDepth > 0)
    }
    public var era: String { metadata.year.map { "\($0 / 10 * 10)年代" } ?? "未分类" }
}

public struct LibraryRoot: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var url: URL
    public var bookmark: Data?
    public init(url: URL) {
        self.url = url
        bookmark = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
    }
    public func resolvedURL() -> URL {
        guard let bookmark else { return url }
        var stale = false
        return (try? URL(resolvingBookmarkData: bookmark, options: .withSecurityScope, relativeTo: nil,
                         bookmarkDataIsStale: &stale)) ?? url
    }
}

public struct Playlist: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var name: String
    public var trackIDs: [UUID]
    public var sourceURL: URL?
    public var importSessionID: UUID?
    public var createdAt = Date()
    public init(name: String, trackIDs: [UUID] = [], sourceURL: URL? = nil) {
        self.name = name; self.trackIDs = trackIDs; self.sourceURL = sourceURL
    }
}

public struct VideoChapter: Codable, Equatable, Sendable {
    public var title: String
    public var start: Double
    public var end: Double?
    public init(title: String, start: Double, end: Double? = nil) { self.title = title; self.start = start; self.end = end }
}
public struct VideoPage: Codable, Equatable, Sendable {
    public var title: String
    public var duration: Double
    public var index: Int
    public init(title: String, duration: Double, index: Int) { self.title = title; self.duration = duration; self.index = index }
}
public struct VideoInfo: Codable, Equatable, Sendable {
    public var title: String
    public var uploader: String
    public var duration: Double
    public var thumbnail: URL?
    public var description: String
    public var chapters: [VideoChapter]
    public var pages: [VideoPage]
    public var tags: [String]
    public var sourceURL: URL?
    public init(title: String, uploader: String = "", duration: Double = 0, thumbnail: URL? = nil,
                description: String = "", chapters: [VideoChapter] = [], pages: [VideoPage] = [],
                tags: [String] = [], sourceURL: URL? = nil) {
        self.title = title; self.uploader = uploader; self.duration = duration; self.thumbnail = thumbnail
        self.description = description; self.chapters = chapters; self.pages = pages; self.tags = tags; self.sourceURL = sourceURL
    }
}

public struct ImportTrack: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var title: String
    public var artist: String
    public var year: Int?
    public var genre: String
    public var startSeconds: Double?
    public var endSeconds: Double?
    public var notes: String
    public var matchedTrackID: UUID?
    public var sourceURL: URL?
    public var selected: Bool
    public var sourceConfirmed = false
    public var artworkURL: URL?
    public var sourceDuration: Double?
    public init(title: String, artist: String = "", year: Int? = nil, genre: String = "",
                startSeconds: Double? = nil, endSeconds: Double? = nil, notes: String = "",
                sourceURL: URL? = nil, selected: Bool = true) {
        self.title = title; self.artist = artist; self.year = year; self.genre = genre
        self.startSeconds = startSeconds; self.endSeconds = endSeconds; self.notes = notes
        self.sourceURL = sourceURL; self.selected = selected
    }
    public var canSlice: Bool {
        guard let startSeconds, let endSeconds else { return false }
        return startSeconds.isFinite && endSeconds.isFinite && startSeconds >= 0 && endSeconds > startSeconds
    }
    public func canAcquire(from video: VideoInfo) -> Bool {
        guard let url = sourceURL ?? video.sourceURL, BilibiliService.isPublicBilibiliURL(url) else { return false }
        if canSlice { return true }
        return sourceConfirmed && startSeconds == nil && endSeconds == nil
    }
}

public struct ImportSession: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var video: VideoInfo
    public var tracks: [ImportTrack]
    public var createdAt = Date()
    public var usedAI = false
    public init(video: VideoInfo, tracks: [ImportTrack]) { self.video = video; self.tracks = tracks }
}

public enum OutputFormat: String, Codable, CaseIterable, Sendable {
    case m4a, flac
    public var label: String { self == .m4a ? "M4A · AAC 256k" : "FLAC · 无损封装" }
}
public struct AppSettings: Codable, Equatable, Sendable {
    public var aiEnabled = false
    public var apiBaseURL = "https://api.openai.com/v1"
    public var model = "gpt-4o-mini"
    public var ytDLPPath = ""
    public var ffmpegPath = ""
    public var outputRoot = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Music/SwiftTune").path
    public var outputFormat: OutputFormat = .m4a
    public var maxConcurrentJobs = 2
    public var autoSyncToNutstore: Bool = false
    public var nutstoreSyncFolder: String = ""
    public var nutstoreSyncPreserveSubfolders: Bool = false
    public init() {}
    private enum CodingKeys: String, CodingKey {
        case aiEnabled, apiBaseURL, model, ytDLPPath, ffmpegPath, outputRoot, outputFormat, maxConcurrentJobs
        case autoSyncToNutstore, nutstoreSyncFolder, nutstoreSyncPreserveSubfolders
    }
    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        aiEnabled = try c.decodeIfPresent(Bool.self, forKey: .aiEnabled) ?? aiEnabled
        apiBaseURL = try c.decodeIfPresent(String.self, forKey: .apiBaseURL) ?? apiBaseURL
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? model
        ytDLPPath = try c.decodeIfPresent(String.self, forKey: .ytDLPPath) ?? ytDLPPath
        ffmpegPath = try c.decodeIfPresent(String.self, forKey: .ffmpegPath) ?? ffmpegPath
        outputRoot = try c.decodeIfPresent(String.self, forKey: .outputRoot) ?? outputRoot
        outputFormat = try c.decodeIfPresent(OutputFormat.self, forKey: .outputFormat) ?? outputFormat
        maxConcurrentJobs = try c.decodeIfPresent(Int.self, forKey: .maxConcurrentJobs) ?? maxConcurrentJobs
        autoSyncToNutstore = try c.decodeIfPresent(Bool.self, forKey: .autoSyncToNutstore) ?? false
        nutstoreSyncFolder = try c.decodeIfPresent(String.self, forKey: .nutstoreSyncFolder) ?? ""
        nutstoreSyncPreserveSubfolders = try c.decodeIfPresent(Bool.self, forKey: .nutstoreSyncPreserveSubfolders) ?? false
    }
}

public enum SwiftTuneError: LocalizedError {
    case message(String)
    public var errorDescription: String? { switch self { case .message(let text): return text } }
}

public enum TimeText {
    public static func format(_ seconds: Double, fractions: Bool = false) -> String {
        guard seconds.isFinite else { return "0:00" }
        let s = Int(max(0, min(seconds, 359_999)))
        let base = s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
        return fractions ? base + String(format: ".%02d", Int((max(0, seconds) - floor(max(0, seconds))) * 100)) : base
    }
    public static func parse(_ string: String) -> Double? {
        let parts = string.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":")
        guard (1...3).contains(parts.count) else { return nil }
        var result = 0.0
        for (index, part) in parts.enumerated() {
            guard let n = Double(part), n.isFinite, n >= 0, (index == 0 || n < 60) else { return nil }
            result = result * 60 + n
        }
        return result.isFinite ? result : nil
    }
}
