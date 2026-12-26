import Foundation
import Combine

public enum SafeFilename {
    public static func sanitize(_ value: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:<>\"|?*\u{0000}").union(.controlCharacters)
        let cleaned = value.components(separatedBy: forbidden).joined(separator: "_")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        var result = ""
        for character in cleaned.prefix(100) {
            guard result.utf8.count + String(character).utf8.count <= 180 else { break }
            result.append(character)
        }
        return result.isEmpty ? "未命名" : result
    }
    public static func trackName(index: Int, artist: String, title: String, format: OutputFormat) -> String {
        String(format: "%02d ", index) + sanitize(artist.isEmpty ? title : "\(artist) - \(title)") + "." + format.rawValue
    }
}

public enum SliceCommand {
    public static func arguments(input: URL, output: URL, track: ImportTrack, album: String, index: Int,
                                 format: OutputFormat, artwork: URL? = nil) throws -> [String] {
        if track.startSeconds != nil || track.endSeconds != nil {
            guard track.canSlice else { throw SwiftTuneError.message("时间范围无效，请设置开始和结束时间。") }
        }
        var args = ["-hide_banner", "-nostdin", "-y"]
        // Input seeking applies only to audio. With re-encoding, ffmpeg's default accurate_seek
        // decodes and discards preroll, while the still cover stays at timestamp zero.
        if let start = track.startSeconds, let end = track.endSeconds {
            args += ["-ss", number(start), "-to", number(end)]
        }
        args += ["-i", input.path]
        if let artwork { args += ["-i", artwork.path] }
        args += ["-map", "0:a:0", "-map_metadata", "-1"]
        if artwork != nil {
            args += ["-map", "1:v:0", "-c:v", format == .m4a ? "mjpeg" : "png",
                     "-disposition:v:0", "attached_pic", "-metadata:s:v:0", "title=Album cover", "-metadata:s:v:0", "comment=Cover (front)"]
            if format == .m4a { args += ["-pix_fmt", "yuvj420p"] }
        } else { args += ["-vn"] }
        if format == .m4a { args += ["-c:a", "aac", "-b:a", "256k", "-movflags", "+faststart"] }
        else { args += ["-c:a", "flac", "-compression_level", "5"] }
        for (key, value) in [("title", track.title), ("artist", track.artist), ("album", album),
                             ("date", track.year.map(String.init) ?? ""), ("genre", track.genre), ("track", String(index))] where !value.isEmpty {
            args += ["-metadata", "\(key)=\(value)"]
        }
        args += ["-progress", "pipe:2", "-nostats", output.path]
        return args
    }
    private static func number(_ value: Double) -> String { String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), value) }
}

public enum JobState: String, Codable, Sendable { case waiting, downloading, slicing, completed, failed, cancelled }
public struct DownloadJob: Identifiable, Sendable {
    public var id = UUID()
    public var importTrackID: UUID
    public var title: String
    public var state: JobState = .waiting
    public var progress: Double = 0
    public var detail = "等待开始"
    public var output: URL?
    public init(track: ImportTrack) { importTrackID = track.id; title = track.title }
}

public actor AudioAcquisition {
    public let paths: AppPaths
    private var inFlight: [String: Task<URL, Error>] = [:]
    public init(paths: AppPaths = .init()) { self.paths = paths }
    public func audio(source: URL, sessionID: UUID, settings: AppSettings,
                      progress: @escaping @Sendable (String) -> Void) async throws -> URL {
        guard BilibiliService.isPublicBilibiliURL(source) else { throw SwiftTuneError.message("仅支持公开 B 站视频链接。") }
        try paths.prepare()
        let directory = paths.sessionsCache.appendingPathComponent(sessionID.uuidString, isDirectory: true).appendingPathComponent(StableHash.string(source.absoluteString), isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let manifest = directory.appendingPathComponent("source.json")
        if let data = try? Data(contentsOf: manifest), let name = try? JSONDecoder().decode(String.self, from: data) {
            let cached = directory.appendingPathComponent(URL(fileURLWithPath: name).lastPathComponent)
            if FileManager.default.fileExists(atPath: cached.path) { return cached }
        }
        let key = directory.path
        if let task = inFlight[key] { return try await task.value }
        let task = Task<URL, Error> {
            let binary = try BinaryLocator.require("yt-dlp", override: settings.ytDLPPath)
            let args = ["--ignore-config", "--no-playlist", "--no-warnings", "--newline", "--progress", "--socket-timeout", "25", "--retries", "2",
                        "-f", "bestaudio/best", "--no-mtime", "--print", "after_move:filepath", "-o", directory.appendingPathComponent("audio.%(ext)s").path, source.absoluteString]
            let result = try await ProcessRunner.run(executable: binary, arguments: args, progress: progress)
            let lines = result.stdout.components(separatedBy: .newlines).filter { !$0.isEmpty }
            guard let path = lines.last, FileManager.default.fileExists(atPath: path),
                  URL(fileURLWithPath: path).deletingLastPathComponent().standardizedFileURL == directory.standardizedFileURL else {
                throw SwiftTuneError.message("下载完成但未找到音频文件。")
            }
            try JSONEncoder().encode(URL(fileURLWithPath: path).lastPathComponent).write(to: manifest, options: .atomic)
            return URL(fileURLWithPath: path)
        }
        inFlight[key] = task
        defer { inFlight[key] = nil }
        return try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
    }
    public func acquire(track: ImportTrack, index: Int, session: ImportSession, settings: AppSettings,
                        update: @escaping @Sendable (JobState, Double, String) -> Void) async throws -> URL {
        guard let source = track.sourceURL ?? session.video.sourceURL else { throw SwiftTuneError.message("请先为这首歌选择公开 B 站来源或拖入本地文件。") }
        guard track.canAcquire(from: session.video) else { throw SwiftTuneError.message("请补齐有效时间范围，或先预览并确认单曲来源。") }
        let knownDuration = track.sourceDuration ?? (source == session.video.sourceURL ? session.video.duration : 0)
        if let end = track.endSeconds, knownDuration > 0, end > knownDuration + 0.05 {
            throw SwiftTuneError.message("结束时间超过来源音频时长，请先更正时间范围。")
        }
        update(.downloading, 0, "获取公开音频")
        let audio = try await audio(source: source, sessionID: session.id, settings: settings) { line in
            if let range = line.range(of: "\\d+(?:\\.\\d+)?%", options: .regularExpression),
               let percent = Double(line[range].dropLast()) { update(.downloading, percent / 100 * 0.65, line) }
        }
        try Task.checkCancellation()
        var cover: URL?
        if let thumbnail = track.artworkURL ?? session.video.thumbnail, thumbnail.scheme == "https" || thumbnail.scheme == "http" {
            let destination = audio.deletingLastPathComponent().appendingPathComponent("cover-\(StableHash.string(thumbnail.absoluteString)).image")
            if FileManager.default.fileExists(atPath: destination.path) { cover = destination }
            else if let data = try? await HTTPClient.data(for: HTTPClient.request(thumbnail)), data.count < 15_000_000 {
                try data.write(to: destination, options: .atomic); cover = destination
            }
        }
        try Task.checkCancellation()
        let folder = URL(fileURLWithPath: (settings.outputRoot as NSString).expandingTildeInPath, isDirectory: true)
            .appendingPathComponent(SafeFilename.sanitize(session.video.title), isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let staging = folder.appendingPathComponent(".\(UUID().uuidString).\(settings.outputFormat.rawValue)")
        defer { try? FileManager.default.removeItem(at: staging) }
        let ffmpeg = try BinaryLocator.require("ffmpeg", override: settings.ffmpegPath)
        let args = try SliceCommand.arguments(input: audio, output: staging, track: track, album: session.video.title,
                                              index: index, format: settings.outputFormat, artwork: cover)
        let duration = track.canSlice ? (track.endSeconds! - track.startSeconds!) : session.video.duration
        update(.slicing, 0.65, "写入音频、标签与封面")
        _ = try await ProcessRunner.run(executable: ffmpeg, arguments: args) { line in
            if line.hasPrefix("out_time_us="), let us = Double(line.dropFirst(12)), duration > 0 {
                update(.slicing, 0.65 + min(1, us / 1_000_000 / duration) * 0.34, "切分 \(TimeText.format(us / 1_000_000)) / \(TimeText.format(duration))")
            }
        }
        try Task.checkCancellation()
        let name = SafeFilename.trackName(index: index, artist: track.artist, title: track.title, format: settings.outputFormat)
        var destination = folder.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: destination.path) {
            destination = folder.appendingPathComponent((name as NSString).deletingPathExtension + " (\(UUID().uuidString.prefix(6)))." + settings.outputFormat.rawValue)
        }
        try FileManager.default.moveItem(at: staging, to: destination)
        update(.completed, 1, "已加入曲库")
        return destination
    }
}

@MainActor public final class DownloadManager: ObservableObject {
    @Published public private(set) var jobs: [DownloadJob] = []
    @Published public private(set) var isRunning = false
    private let acquisition: AudioAcquisition
    private var batch: Task<Void, Never>?
    public var activeCount: Int { jobs.filter { [.waiting, .downloading, .slicing].contains($0.state) }.count }
    public init(paths: AppPaths = .init()) { acquisition = AudioAcquisition(paths: paths) }
    public func start(session: ImportSession, settings: AppSettings,
                      completed: @escaping @MainActor (UUID, URL) async -> Void) {
        guard !isRunning else { return }
        let selected = session.tracks.enumerated().filter { $0.element.selected && $0.element.matchedTrackID == nil }
        guard !selected.isEmpty else { return }
        let newJobs = selected.map { DownloadJob(track: $0.element) }
        jobs += newJobs; isRunning = true
        batch = Task {
            await withTaskGroup(of: Void.self) { group in
                var next = 0
                func enqueue(_ offset: Int) {
                    let job = newJobs[offset], row = selected[offset]
                    group.addTask { [acquisition = self.acquisition] in
                        do {
                            try Task.checkCancellation()
                            let output = try await acquisition.acquire(track: row.element, index: row.offset + 1, session: session, settings: settings) { state, value, text in
                                Task { @MainActor in self.update(job.id, state: state, progress: value, detail: text) }
                            }
                            await self.finish(job.id, output: output)
                            await completed(row.element.id, output)
                        } catch is CancellationError { await self.update(job.id, state: .cancelled, progress: 0, detail: "已取消") }
                        catch { await self.update(job.id, state: .failed, progress: 0, detail: error.localizedDescription) }
                    }
                }
                for _ in 0..<min(max(1, min(3, settings.maxConcurrentJobs)), selected.count) { enqueue(next); next += 1 }
                for await _ in group {
                    if next < selected.count && !Task.isCancelled { enqueue(next); next += 1 }
                }
            }
            for index in jobs.indices where jobs[index].state == .waiting { jobs[index].state = .cancelled; jobs[index].detail = "已取消" }
            isRunning = false; batch = nil
        }
    }
    private func update(_ id: UUID, state: JobState, progress: Double, detail: String) {
        guard let index = jobs.firstIndex(where: { $0.id == id }), ![.completed, .cancelled, .failed].contains(jobs[index].state) else { return }
        jobs[index].state = state; jobs[index].progress = max(0, min(1, progress)); jobs[index].detail = detail
    }
    private func finish(_ id: UUID, output: URL) {
        if let index = jobs.firstIndex(where: { $0.id == id }) { jobs[index].state = .completed; jobs[index].progress = 1; jobs[index].detail = "已加入曲库"; jobs[index].output = output }
    }
    public func cancel() { batch?.cancel() }
    public func clearFinished() { jobs.removeAll { [.completed, .failed, .cancelled].contains($0.state) } }
}
