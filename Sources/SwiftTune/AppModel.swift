import SwiftUI
import AppKit
import SwiftTuneCore

enum Destination: Hashable { case workbench, tasks, all, artists, eras, recent, playlist(UUID) }
enum InspectorTab: String, CaseIterable { case lyrics = "歌词", queue = "队列", details = "详情" }
struct UserNotice: Identifiable { let id = UUID(); let title: String; let text: String }

private actor NutstoreSyncWorker {
    func sync(_ track: Track, settings: AppSettings, playlistName: String?) throws -> NutstoreSyncResult {
        try NutstoreSyncService().sync(track: track, settings: settings, playlistName: playlistName)
    }
}
private struct NutstoreSyncJob: Hashable {
    let trackID: UUID
    let folder: String
    let group: String
}

@MainActor final class AppModel: ObservableObject {
    @Published var tracks: [Track] = []
    @Published var roots: [LibraryRoot] = []
    @Published var playlists: [Playlist] = []
    @Published var sessions: [ImportSession] = []
    @Published var session: ImportSession?
    @Published var settings = AppSettings()
    @Published public private(set) var hasAPIKey: Bool
    @Published var destination: Destination? = .workbench
    @Published var search = ""
    @Published var inspectorVisible = true
    @Published var inspectorTab: InspectorTab = .lyrics
    @Published var isScanning = false
    @Published var scanDetail = ""
    @Published var isAnalyzing = false
    @Published var analysisDetail = ""
    @Published var notice: UserNotice?
    @Published var qualityUpgrade: QualityUpgradeController?
    @Published var toast = ""
    @Published var lyrics: LyricsResult?
    @Published var isFetchingLyrics = false
    @Published var isEnriching = false
    @Published var selectedTrackID: UUID?
    @Published var invalidTimeRows: Set<UUID> = []
    @Published private(set) var nutstoreSyncCount = 0
    let paths: AppPaths
    let player: AudioPlayerEngine
    let downloads: DownloadManager
    private let store: JSONStore
    private var loaded = false
    private var scanTask: Task<Void, Never>?
    private var analysisTask: Task<Void, Never>?
    private var lyricsTask: Task<Void, Never>?
    private var saveTask: Task<Void, Never>?
    private let nutstoreSyncWorker = NutstoreSyncWorker()
    private var nutstoreSyncTasks: [NutstoreSyncJob: Task<Void, Never>] = [:]
    init(paths: AppPaths = .init(), player: AudioPlayerEngine? = nil, loadFromDisk: Bool = true, keyPresence: Bool? = nil) {
        self.paths = paths; store = JSONStore(paths: paths)
        self.player = player ?? AudioPlayerEngine(); downloads = DownloadManager(paths: paths)
        _hasAPIKey = Published(initialValue: keyPresence ?? !KeychainStore.read().trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        if loadFromDisk { Task { await load() } } else { loaded = true }
    }
    var noticePresentation: Binding<Bool> {
        Binding(get: { self.notice != nil }, set: { if !$0 { self.notice = nil } })
    }
    private func load() async {
        do {
            let loadedTracks: [Track] = try await store.load("library", default: [])
            let loadedRoots: [LibraryRoot] = try await store.load("folders", default: [])
            let loadedPlaylists: [Playlist] = try await store.load("playlists", default: [])
            let loadedSessions: [ImportSession] = try await store.load("imports", default: [])
            let loadedSettings: AppSettings = try await store.load("settings", default: .init())
            tracks = await AudioMetadataReader.resolvingMissingFormats(in: loadedTracks)
            roots = loadedRoots; playlists = loadedPlaylists; sessions = loadedSessions
            settings = loadedSettings; session = loadedSessions.first; loaded = true
        } catch { report(error, title: "无法读取曲库，原文件已保留") }
    }
    func save() {
        guard loaded else { return }
        if let session {
            if let index = sessions.firstIndex(where: { $0.id == session.id }) { sessions[index] = session }
            else { sessions.insert(session, at: 0) }
        }
        saveTask?.cancel()
        let library = tracks, folders = roots, lists = playlists, imports = sessions, configuration = settings
        saveTask = Task {
            // Coalesce text edits, while all writes stay atomic and serialized by the store actor.
            do {
                try await Task.sleep(for: .milliseconds(250)); try Task.checkCancellation()
                try await store.save(library, name: "library"); try await store.save(folders, name: "folders")
                try await store.save(lists, name: "playlists"); try await store.save(imports, name: "imports")
                try await store.save(configuration, name: "settings")
            } catch is CancellationError {} catch { report(error, title: "保存失败") }
        }
    }
    func saveAPIKey(_ rawKey: String) throws {
        let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        try KeychainStore.save(key)
        hasAPIKey = !key.isEmpty
        settings.aiEnabled = hasAPIKey
        save()
    }
    func flush() async {
        guard loaded else { return }
        if let upgrade = qualityUpgrade { upgrade.close(); await upgrade.cleanupTask?.value }
        // Let in-flight atomic copies finish and save their alias links before exiting.
        for task in Array(nutstoreSyncTasks.values) { await task.value }
        saveTask?.cancel()
        if let session {
            sessions.removeAll { $0.id == session.id }; sessions.insert(session, at: 0)
        }
        do {
            try await store.save(tracks, name: "library"); try await store.save(roots, name: "folders")
            try await store.save(playlists, name: "playlists"); try await store.save(sessions, name: "imports")
            try await store.save(settings, name: "settings")
        } catch { report(error, title: "保存失败") }
    }
    func report(_ error: Error, title: String = "操作未完成") { notice = UserNotice(title: title, text: error.localizedDescription) }
    func openQualityUpgrade(_ track: Track) {
        guard qualityUpgrade == nil else { return }
        guard !isScanning, !isSyncingToNutstore(track) else { toast = "请等待当前扫描或同步完成，再比较音质版本。"; return }
        qualityUpgrade = QualityUpgradeController(original: track, paths: paths, settings: settings, mainPlayer: player) { [weak self] result in
            self?.applyQualityReplacement(result)
        }
    }
    func applyQualityReplacement(_ result: QualityReplacementResult) {
        let upgraded = result.track
        if let index = tracks.firstIndex(where: { $0.id == upgraded.id }) { tracks[index] = upgraded }
        else { tracks.append(upgraded) }
        // A sync destination may already have been scanned as a standalone entry.
        for copy in upgraded.syncedCopyURLs ?? [] {
            let merged = LibraryFileIdentity.recordCopy(copy, sourceID: upgraded.id, in: tracks)
            tracks = merged.tracks; remapTrackReferences(merged.replacedIDs)
        }
        let refreshed = tracks.first { $0.id == upgraded.id } ?? upgraded
        player.replaceAudio(refreshed)
        toast = result.warning ?? "已替换 · \(upgraded.metadata.title) · 旧音频已移到废纸篓"
        save()
    }
    var nutstoreFolder: URL? {
        guard tracks.isEmpty else { return nil }
        return defaultNutstoreFolder
    }
    var defaultNutstoreFolder: URL? {
        let candidate = NutstoreSyncService().defaultDirectory
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: candidate.path, isDirectory: &directory) && directory.boolValue ? candidate : nil
    }
    func chooseNutstoreFolder() -> Bool {
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false
        panel.canCreateDirectories = true; panel.prompt = "选择同步文件夹"; panel.message = "选择由坚果云客户端同步的本地音乐文件夹。"
        if panel.runModal() == .OK, let url = panel.url { settings.nutstoreSyncFolder = url.path; save(); return true }
        return false
    }
    func setAutoSyncToNutstore(_ enabled: Bool) {
        if enabled && settings.nutstoreSyncFolder.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if let folder = defaultNutstoreFolder { settings.nutstoreSyncFolder = folder.path }
            else if !chooseNutstoreFolder() { settings.autoSyncToNutstore = false; save(); return }
        }
        settings.autoSyncToNutstore = enabled; save()
    }
    func isSyncingToNutstore(_ track: Track) -> Bool { nutstoreSyncTasks.keys.contains { $0.trackID == track.id } }
    func syncTrackToNutstore(_ track: Track, playlistName: String? = nil) {
        let configuration = settings
        let job = NutstoreSyncJob(trackID: track.id, folder: configuration.nutstoreSyncFolder,
                                 group: configuration.nutstoreSyncPreserveSubfolders ? (playlistName ?? track.metadata.album) : "")
        guard nutstoreSyncTasks[job] == nil else { return }
        nutstoreSyncCount += 1
        nutstoreSyncTasks[job] = Task {
            defer { nutstoreSyncTasks[job] = nil; nutstoreSyncCount -= 1 }
            do {
                let result = try await nutstoreSyncWorker.sync(track, settings: configuration, playlistName: playlistName)
                let merged = LibraryFileIdentity.recordCopy(result.destinationURL, sourceID: track.id, in: tracks)
                tracks = merged.tracks
                remapTrackReferences(merged.replacedIDs)
                if let warning = result.sidecarWarning { toast = warning }
                else if result.skippedAlreadyInside { toast = "已在坚果云文件夹中，无需复制 · \(track.metadata.title)" }
                else if result.skippedDuplicate { toast = "坚果云已有相同文件，已跳过重复 · \(track.metadata.title)" }
                else { toast = "已同步到坚果云 · \(result.destinationURL.lastPathComponent)" }
                save()
            } catch { toast = "坚果云同步未完成，曲库中的音乐已保留：\(error.localizedDescription)" }
        }
    }
    private func remapTrackReferences(_ replacements: [UUID: UUID]) {
        guard !replacements.isEmpty else { return }
        for index in playlists.indices { playlists[index].trackIDs = playlists[index].trackIDs.map { replacements[$0] ?? $0 } }
        for index in sessions.indices {
            for row in sessions[index].tracks.indices {
                if let old = sessions[index].tracks[row].matchedTrackID { sessions[index].tracks[row].matchedTrackID = replacements[old] ?? old }
            }
        }
        if session != nil {
            for index in session!.tracks.indices {
                if let old = session!.tracks[index].matchedTrackID { session!.tracks[index].matchedTrackID = replacements[old] ?? old }
            }
        }
        if let id = selectedTrackID { selectedTrackID = replacements[id] ?? id }
        let refreshed = replacements.compactMapValues { id in tracks.first { $0.id == id } }
        player.replaceReferences(refreshed)
    }
    func chooseAudioFiles(to playlistID: UUID? = nil) {
        let panel = NSOpenPanel(); panel.canChooseDirectories = false; panel.allowsMultipleSelection = true; panel.prompt = "添加音乐"
        if panel.runModal() == .OK { importFiles(panel.urls, to: playlistID) }
    }
    private func registerLocalFile(_ url: URL) async throws -> Track {
        guard url.isFileURL, LibraryScanner.supportedExtensions.contains(url.pathExtension.lowercased()) else {
            throw SwiftTuneError.message("请选择支持的本地音频文件。")
        }
        if let existing = LibraryFileIdentity.matchingTrack(for: url, in: tracks), FileManager.default.fileExists(atPath: existing.url.path) { return existing }
        let canonical = LibraryFileIdentity.canonical(url)
        var track = try await AudioMetadataReader(paths: paths).read(canonical)
        // Another ingestion can finish while metadata is loading.
        if let existing = LibraryFileIdentity.matchingTrack(for: canonical, in: tracks) {
            if FileManager.default.fileExists(atPath: existing.url.path) { return existing }
            track.id = existing.id; track.addedAt = existing.addedAt
            track.syncedCopyURLs = ((existing.syncedCopyURLs ?? []) + [existing.url]).filter { LibraryFileIdentity.canonical($0) != canonical }
            if existing.metadataEdited { track.metadata.preserveEditorialFields(from: existing.metadata); track.metadataEdited = true }
            if let index = tracks.firstIndex(where: { $0.id == existing.id }) { tracks[index] = track; return track }
        }
        tracks.append(track); return track
    }
    func importFiles(_ urls: [URL], to playlistID: UUID? = nil) {
        Task {
            var imported = 0, failures: [String] = []
            for url in urls {
                let scoped = url.startAccessingSecurityScopedResource(); defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                do {
                    let track = try await registerLocalFile(url)
                    if let playlistID { add(track, to: playlistID) }
                    else if settings.autoSyncToNutstore { syncTrackToNutstore(track) }
                    imported += 1; save()
                } catch { failures.append("\(url.lastPathComponent)：\(error.localizedDescription)") }
            }
            toast = failures.isEmpty ? "已添加 \(imported) 首音乐" : "已添加 \(imported) 首；部分文件未读取：\(failures.prefix(3).joined(separator: "；"))"
        }
    }
    func chooseFolders() {
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false
        panel.allowsMultipleSelection = true; panel.prompt = "添加到曲库"
        if panel.runModal() == .OK { for url in panel.urls { addRoot(url) }; scan() }
    }
    func addRoot(_ url: URL) {
        guard !roots.contains(where: { LibraryFileIdentity.canonical($0.resolvedURL()) == LibraryFileIdentity.canonical(url) }) else { return }
        roots.append(LibraryRoot(url: url)); save()
    }
    func removeRoot(_ id: UUID) {
        guard !isScanning, let removed = roots.first(where: { $0.id == id }) else { return }
        roots.removeAll { $0.id == id }
        tracks = tracks.compactMap { track in
            guard LibraryFileIdentity.contains(track.url, in: removed.resolvedURL()),
                  !roots.contains(where: { LibraryFileIdentity.contains(track.url, in: $0.resolvedURL()) }) else { return track }
            guard let copy = track.syncedCopyURLs?.first(where: { copy in
                FileManager.default.fileExists(atPath: copy.path) && roots.contains { LibraryFileIdentity.contains(copy, in: $0.resolvedURL()) }
            }) else { return nil }
            var retained = track; retained.url = copy
            retained.syncedCopyURLs = ((track.syncedCopyURLs ?? []) + [track.url]).filter { LibraryFileIdentity.canonical($0) != LibraryFileIdentity.canonical(copy) }
            return retained
        }
        let retained = Set(tracks.map(\.id))
        for index in playlists.indices { playlists[index].trackIDs.removeAll { !retained.contains($0) } }
        matchLocal(); save()
    }
    func scan() {
        guard !isScanning else { return }
        guard qualityUpgrade == nil else { toast = "关闭音质试听窗口后可重新扫描曲库。"; return }
        isScanning = true; scanDetail = "准备扫描…"
        let folders = roots, previous = tracks, scanner = LibraryScanner(paths: paths)
        scanTask = Task {
            defer { isScanning = false; scanTask = nil }
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    try await scanner.scan(roots: folders, existing: previous) { count, name in
                        Task { @MainActor in self.scanDetail = "已发现 \(count) 首 · \(name)" }
                    }
                }.value
                try Task.checkCancellation()
                // Keep standalone dropped/imported files outside managed folder roots.
                let standalone = previous.filter { track in !folders.contains { LibraryFileIdentity.contains(track.url, in: $0.resolvedURL()) } && FileManager.default.fileExists(atPath: track.url.path) }
                let current = Dictionary(tracks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                var scanned = result.tracks.map { track -> Track in
                    guard let latest = current[track.id], latest.metadataEdited else { return track }
                    var track = track; track.metadata.preserveEditorialFields(from: latest.metadata); track.metadataEdited = true; return track
                }
                let priorIDs = Set(previous.map(\.id)), scannedIDs = Set(scanned.map(\.id))
                scanned += tracks.filter { !priorIDs.contains($0.id) && !scannedIDs.contains($0.id) }
                let mergedIDs = Set(scanned.map(\.id))
                let mergedTracks = scanned + standalone.filter { !mergedIDs.contains($0.id) }
                // A copy may complete while this scan was in flight; reconcile against current links.
                tracks = mergedTracks
                for linked in current.values {
                    for copy in linked.syncedCopyURLs ?? [] {
                        let merge = LibraryFileIdentity.recordCopy(copy, sourceID: linked.id, in: tracks)
                        tracks = merge.tracks; remapTrackReferences(merge.replacedIDs)
                    }
                }
                player.replaceReferences(Dictionary(tracks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }))
                toast = "曲库已更新 · \(tracks.count) 首"
                if !result.warnings.isEmpty { notice = UserNotice(title: "扫描完成，部分文件未读取", text: result.warnings.prefix(8).joined(separator: "\n")) }
                matchLocal(); save()
            } catch is CancellationError {} catch { report(error) }
        }
    }
    func analyze(input: String, plainText: Bool, name: String, comments: String) {
        guard !isAnalyzing else { return }
        isAnalyzing = true; analysisDetail = plainText ? "解析文字歌单…" : "获取公开视频信息…"
        analysisTask = Task {
            defer { isAnalyzing = false; analysisTask = nil }
            do {
                let video: VideoInfo
                if plainText { video = VideoInfo(title: name.trimmingCharacters(in: .whitespaces).isEmpty ? "我的文字歌单" : name, description: input) }
                else { video = try await BilibiliService(ytDLPOverride: settings.ytDLPPath).fetch(input) }
                var rows = TracklistParser.parse(video: video, additionalText: comments)
                var aiSucceeded = false
                if settings.aiEnabled {
                    let key = KeychainStore.read()
                    if !key.isEmpty {
                        analysisDetail = "AI 正在整理歌单…"
                        do {
                            rows = try await AITracklistClient(settings: settings, apiKey: key).enhance(video: video, pastedComments: comments, deterministic: rows)
                            aiSucceeded = true
                        } catch is CancellationError { throw CancellationError() }
                        catch { toast = "AI 暂不可用，已使用本地解析：\(error.localizedDescription)" }
                    } else { toast = "未配置 AI 密钥，已使用本地解析" }
                }
                try Task.checkCancellation()
                var imported = ImportSession(video: video, tracks: rows); imported.usedAI = aiSucceeded
                session = imported; invalidTimeRows.removeAll(); matchLocal(); save()
                if rows.isEmpty { toast = "未找到歌曲。可粘贴简介或评论歌单，或手动添加行。" }
            } catch is CancellationError {} catch { report(error, title: "解析失败") }
        }
    }
    func cancelAnalysis() { analysisTask?.cancel() }
    func matchLocal() {
        guard session != nil else { return }
        for index in session!.tracks.indices {
            if let id = session!.tracks[index].matchedTrackID, tracks.contains(where: { $0.id == id }) { continue }
            session!.tracks[index].matchedTrackID = TrackMatcher.bestMatch(for: session!.tracks[index], in: tracks)?.track.id
        }
        save()
    }
    func rowBinding(_ row: ImportTrack) -> Binding<ImportTrack> {
        Binding(get: { self.session?.tracks.first { $0.id == row.id } ?? row }, set: { updated in
            guard let index = self.session?.tracks.firstIndex(where: { $0.id == row.id }) else { return }
            self.session?.tracks[index] = updated; self.save()
        })
    }
    func addImportRow() {
        if session == nil { session = ImportSession(video: VideoInfo(title: "我的歌单"), tracks: []) }
        session?.tracks.append(ImportTrack(title: "")); save()
    }
    func removeImportRow(_ id: UUID) { session?.tracks.removeAll { $0.id == id }; invalidTimeRows.remove(id); save() }
    func acquireMissing(only id: UUID? = nil) {
        guard var request = session else { return }
        if let id { for index in request.tracks.indices { request.tracks[index].selected = request.tracks[index].id == id } }
        // Untimed rows need a separately chosen source; never silently save the full compilation for one song.
        request.tracks = request.tracks.map { row in
            var row = row
            if !row.canAcquire(from: request.video) || invalidTimeRows.contains(row.id) { row.selected = false }
            return row
        }
        guard request.tracks.contains(where: { $0.selected && $0.matchedTrackID == nil }) else {
            toast = "没有可处理的缺失歌曲。请补齐时间范围，或为单曲预览确认公开来源。"; return
        }
        addRoot(URL(fileURLWithPath: (settings.outputRoot as NSString).expandingTildeInPath, isDirectory: true))
        let sessionID = request.id
        downloads.start(session: request, settings: settings) { [weak self] rowID, url in
            guard let self else { return }
            await self.linkLocalFile(url, rowID: rowID, sessionID: sessionID)
        }
    }
    func linkLocalFile(_ url: URL, rowID: UUID, sessionID: UUID? = nil) async {
        do {
            let scoped = url.startAccessingSecurityScopedResource(); defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let track = try await registerLocalFile(url)
            let targetID = sessionID ?? session?.id
            var playlistName: String?
            if session?.id == targetID, let index = session?.tracks.firstIndex(where: { $0.id == rowID }) {
                playlistName = session?.video.title
                session?.tracks[index].matchedTrackID = track.id
                syncImportPlaylist()
            } else if let index = sessions.firstIndex(where: { $0.id == targetID }), let row = sessions[index].tracks.firstIndex(where: { $0.id == rowID }) {
                playlistName = sessions[index].video.title
                sessions[index].tracks[row].matchedTrackID = track.id
                syncPlaylist(for: sessions[index])
            }
            save()
            if settings.autoSyncToNutstore { syncTrackToNutstore(track, playlistName: playlistName) }
        } catch { report(error) }
    }
    func syncPlaylist(for imported: ImportSession) {
        let ids = imported.tracks.compactMap(\.matchedTrackID)
        if let index = playlists.firstIndex(where: { $0.importSessionID == imported.id }) { playlists[index].trackIDs = ids }
        else {
            var playlist = Playlist(name: imported.video.title, trackIDs: ids, sourceURL: imported.video.sourceURL)
            playlist.importSessionID = imported.id; playlists.append(playlist)
        }
    }
    func syncImportPlaylist(play: Bool = false) {
        guard let session else { return }
        syncPlaylist(for: session); save()
        if play {
            let matched = session.tracks.compactMap { row in tracks.first { $0.id == row.matchedTrackID } }
            if matched.isEmpty { toast = "先匹配本地文件或补齐音频，即可播放歌单。" }
            else { player.play(matched) }
        }
    }
    func createPlaylist(_ name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }; let playlist = Playlist(name: name)
        playlists.append(playlist); destination = .playlist(playlist.id); save()
    }
    func add(_ track: Track, to playlistID: UUID) {
        guard let index = playlists.firstIndex(where: { $0.id == playlistID }), !playlists[index].trackIDs.contains(track.id) else { return }
        playlists[index].trackIDs.append(track.id); save()
        if settings.autoSyncToNutstore { syncTrackToNutstore(track, playlistName: playlists[index].name) }
    }
    func remove(_ track: Track, from playlistID: UUID) {
        guard let index = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        playlists[index].trackIDs.removeAll { $0 == track.id }; save()
    }
    func loadLyrics(for track: Track?) {
        lyricsTask?.cancel(); lyrics = nil; isFetchingLyrics = false
        guard let track else { return }
        lyrics = LyricsService(paths: paths).local(for: track)
    }
    func fetchLyrics(for track: Track? = nil) {
        guard let track = track ?? player.currentTrack else { return }
        lyricsTask?.cancel(); isFetchingLyrics = true
        lyricsTask = Task {
            defer { isFetchingLyrics = false }
            do {
                let result = try await LyricsService(paths: paths).fetch(for: track)
                try Task.checkCancellation()
                if player.currentTrack?.id == track.id { lyrics = result }
                toast = "歌词已缓存 · \(track.metadata.title)"
            } catch is CancellationError {} catch { report(error, title: "歌词未匹配") }
        }
    }
    func enrich(_ requested: [Track]) {
        guard !isEnriching else { return }
        isEnriching = true
        Task {
            defer { isEnriching = false }
            var success = 0, failures: [String] = []
            for track in requested {
                do {
                    let updated = try await MetadataEnricher(paths: paths).enrich(track)
                    if let index = tracks.firstIndex(where: { $0.id == track.id }) { tracks[index] = updated; player.refreshTrack(updated) }; success += 1
                } catch { failures.append("\(track.metadata.title)：\(error.localizedDescription)") }
                if LyricsService(paths: paths).local(for: track) == nil {
                    _ = try? await LyricsService(paths: paths).fetch(for: track)
                }
            }
            toast = "补全完成 · \(success)/\(requested.count) 首"; save(); loadLyrics(for: player.currentTrack)
            if !failures.isEmpty { notice = UserNotice(title: "部分歌曲未找到匹配", text: failures.prefix(6).joined(separator: "\n")) }
        }
    }
    func updateMetadata(_ trackID: UUID, _ metadata: AudioMetadata) {
        guard let index = tracks.firstIndex(where: { $0.id == trackID }) else { return }
        tracks[index].metadata = metadata; tracks[index].metadataEdited = true; save()
        player.refreshTrack(tracks[index])
    }
    func reveal(_ url: URL) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    func toggleInspector(_ tab: InspectorTab) {
        if inspectorVisible && inspectorTab == tab { inspectorVisible = false }
        else { inspectorTab = tab; inspectorVisible = true }
    }
}
