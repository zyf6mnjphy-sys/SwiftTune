import Foundation
import AppKit
import SwiftTuneCore

@MainActor final class QualityUpgradeController: ObservableObject, Identifiable {
    let id = UUID()
    let original: Track
    let audition: AuditionPlayer
    let service: QualityUpgradeService
    let workspace: URL
    let settings: AppSettings
    private let mainPlayer: AudioPlayerEngine
    private let didReplace: (QualityReplacementResult) -> Void
    @Published var query: String
    @Published var sortOrder: QualitySortOrder = .quality
    @Published var enabledSources = AudioCandidateSource.defaults
    @Published private(set) var sourceStatuses: [QualitySourceStatus] = []
    @Published private(set) var candidates: [QualityCandidate] = []
    @Published private(set) var selectedID: UUID?
    @Published private(set) var isSearching = false
    @Published private(set) var isPreparing = false
    @Published private(set) var isReplacing = false
    @Published private(set) var error = ""
    @Published private(set) var message = ""
    @Published private(set) var progress = ""
    @Published private(set) var replaced = false
    private var history = QualitySearchHistory()
    private var searchTask: Task<Void, Never>?
    private var inspectionTasks: [UUID: Task<Void, Never>] = [:]
    private var preparationTask: Task<Void, Never>?
    private var replacementTask: Task<Void, Never>?
    private(set) var cleanupTask: Task<Void, Never>?
    private var closed = false
    var isBusy: Bool { isSearching || isPreparing || isReplacing }
    var selected: QualityCandidate? { candidates.first { $0.id == selectedID } }
    var visibleCandidates: [QualityCandidate] {
        let visible = candidates.filter {
            $0.queryVariant == "直接链接" || !AudioCandidateSource.searchable.contains($0.source) || enabledSources.contains($0.source)
        }
        return QualityUpgradeService.ranked(visible, by: sortOrder)
    }
    var comparison: QualityComparison? { selected.map { QualityComparison(original: original, candidate: $0) } }
    init(original: Track, paths: AppPaths, settings: AppSettings, mainPlayer: AudioPlayerEngine,
         audioEnabled: Bool = true, didReplace: @escaping (QualityReplacementResult) -> Void) {
        self.original = original; self.settings = settings; self.mainPlayer = mainPlayer; self.didReplace = didReplace
        service = QualityUpgradeService(paths: paths); workspace = service.workspace(trackID: original.id, sessionID: id)
        query = QualityUpgradeService.query(for: original, round: 0)
        _ = history.nextQuery(for: original)
        mainPlayer.beginAudition()
        audition = AuditionPlayer(original: original, audioEnabled: audioEnabled)
    }
    func search(nextBatch: Bool = false) {
        guard !isBusy, !closed, !replaced else { return }
        if nextBatch { query = history.nextQuery(for: original) }
        error = ""; message = ""; isSearching = true; sourceStatuses = []
        let keywords = query, seen = history.seen, sources = enabledSources
        searchTask = Task {
            defer { isSearching = false; searchTask = nil; scheduleInspections() }
            do {
                let results = try await service.searchAll(query: keywords, original: original, settings: settings, sources: sources, excluding: seen)
                try Task.checkCancellation()
                sourceStatuses = results.sources
                let fresh = history.accept(results.candidates)
                candidates.insert(contentsOf: fresh, at: 0)
                message = fresh.isEmpty ? "没有新候选。已排除看过的链接与无关结果，可换关键词、粘贴直链或导入本地音频。" : "找到 \(fresh.count) 个新版本 · 码率为平台估值，试听后显示实测音质"
            } catch is CancellationError {} catch { if !closed { self.error = error.localizedDescription } }
        }
    }
    // Keep the list interactive. Recompute its order from each row’s metadata,
    // while playback and selection continue to use the stable candidate ID.
    private func scheduleInspections() {
        guard !closed, !isSearching, !isReplacing, !replaced else { return }
        let client = PublicAudioSearch(session: service.session)
        for row in visibleCandidates where row.needsInspection && inspectionTasks[row.id] == nil {
            guard inspectionTasks.count < 3 else { break }
            update(row.id) { $0.inspection = .checking }
            inspectionTasks[row.id] = Task { [weak self, settings] in
                defer {
                    self?.inspectionTasks[row.id] = nil
                    self?.scheduleInspections()
                }
                do {
                    let result = try await client.inspect(row, settings: settings)
                    try Task.checkCancellation()
                    guard let self, !closed, !replaced else { return }
                    update(row.id) { $0.applyInspection(result) }
                } catch {
                    guard let self, !closed else { return }
                    update(row.id) {
                        if $0.inspection == .checking {
                            $0.inspection = Task.isCancelled ? .pending : PublicAudioSearch.inspectionFailure(error)
                        }
                    }
                }
            }
        }
    }

    func retryInspection(_ row: QualityCandidate) {
        guard !closed, !replaced, row.supportsInspection else { return }
        update(row.id) {
            if case .unavailable = $0.inspection { $0.inspection = .pending }
        }
        scheduleInspections()
    }

    func toggleSource(_ source: AudioCandidateSource) {
        guard !isBusy, !replaced else { return }
        if enabledSources.remove(source) == nil { enabledSources.insert(source) }
        if !enabledSources.contains(source) {
            for row in candidates where row.source == source { inspectionTasks[row.id]?.cancel() }
        }
        scheduleInspections()
        if selected?.source == source && !enabledSources.contains(source) { audition.select(.original, autoplay: false); selectedID = nil }
    }
    func importLocalFile() {
        guard !isBusy, !closed, !replaced else { return }
        let panel = NSOpenPanel(); panel.canChooseDirectories = false; panel.allowsMultipleSelection = false
        panel.prompt = "导入对比"; panel.message = "仅复制到临时试听缓存，不改动选中的本地文件。"
        if panel.runModal() == .OK, let url = panel.url { addLocalCandidate(url) }
    }
    func addLocalCandidate(_ url: URL) {
        guard !isBusy, !closed, !replaced else { return }
        let name = FilenameParser.parse(url.lastPathComponent)
        let row = QualityCandidate(title: name.title, uploader: name.artist.isEmpty ? "本地 / 已挂载 NAS" : name.artist, sourceURL: url,
                                   queryVariant: "本地对比", originalDuration: original.metadata.duration)
        candidates.insert(row, at: 0); prepare(row)
    }
    func prepare(_ row: QualityCandidate) {
        guard !isBusy, !closed, !replaced else { return }
        if row.preview != nil { select(row); return }
        error = ""; message = ""; isPreparing = true; progress = "准备试听音频…"
        inspectionTasks[row.id]?.cancel()
        update(row.id) { $0.status = .downloading }
        let report = progressReporter()
        preparationTask = Task {
            defer { isPreparing = false; preparationTask = nil; progress = "" }
            do {
                let candidate = try await service.prepare(row, workspace: workspace, settings: settings, progress: report)
                try Task.checkCancellation()
                update(row.id) { $0 = candidate }; select(candidate)
            } catch is CancellationError { update(row.id) { $0.status = .candidate } }
            catch { update(row.id) { $0.status = .failed(error.localizedDescription) }; if !closed { self.error = error.localizedDescription } }
        }
    }
    func select(_ candidate: QualityCandidate) {
        guard !closed, !isReplacing, let preview = candidate.preview else { return }
        selectedID = candidate.id
        let track = Track(id: candidate.id, url: preview.url, metadata: preview.metadata, fileSize: candidate.fileSizeBytes)
        audition.setCandidate(track); audition.select(.candidate, autoplay: true)
        if let failure = audition.engine.error { error = failure }
    }
    func playOriginal() {
        audition.select(.original, autoplay: true)
        if let failure = audition.engine.error { error = failure }
    }
    func skip(_ row: QualityCandidate) {
        guard !isBusy, !closed else { return }
        if selectedID == row.id { audition.select(.original, autoplay: false); selectedID = nil }
        inspectionTasks[row.id]?.cancel()
        update(row.id) { $0.status = .skipped; $0.inspection = .pending }
    }
    func replace() {
        guard !isBusy, !closed, !replaced, let candidate = selected, candidate.preview != nil else { return }
        audition.engine.pause(); isReplacing = true; error = ""; message = ""; progress = "写入新音频、标签与封面…"
        let report = progressReporter()
        inspectionTasks.values.forEach { $0.cancel() }
        replacementTask = Task {
            defer { isReplacing = false; replacementTask = nil; progress = ""; scheduleInspections() }
            do {
                let result = try await service.replaceTrackAudio(original: original, candidate: candidate, settings: settings, progress: report)
                // A committed transaction must be registered even if the sheet closed meanwhile.
                didReplace(result); replaced = true
                message = result.warning ?? "已替换。旧音频已移到废纸篓，歌单和歌词保持关联。"
                audition.stop()
            } catch is CancellationError {} catch { if !closed { self.error = error.localizedDescription } }
        }
    }
    func close() {
        guard !closed else { return }; closed = true
        let tasks = [searchTask, preparationTask, replacementTask].compactMap { $0 } + Array(inspectionTasks.values)
        tasks.forEach { $0.cancel() }; audition.stop(); mainPlayer.endAudition()
        let service = service, workspace = workspace
        cleanupTask = Task {
            for task in tasks { await task.value }
            await Task.detached(priority: .utility) { try? service.cleanup(workspace: workspace) }.value
        }
    }
    private func update(_ id: UUID, _ body: (inout QualityCandidate) -> Void) {
        if let index = candidates.firstIndex(where: { $0.id == id }) { body(&candidates[index]) }
    }
    private func progressReporter() -> @Sendable (String) -> Void {
        { [weak self] line in
            Task { @MainActor [weak self] in
                guard let self, !self.closed, self.isPreparing || self.isReplacing else { return }
                self.progress = line
            }
        }
    }
}
