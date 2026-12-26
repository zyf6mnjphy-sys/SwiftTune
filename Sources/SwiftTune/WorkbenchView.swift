import SwiftUI
import AppKit
import SwiftTuneCore

struct WorkbenchView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var downloads: DownloadManager
    @State private var plainText = false
    @State private var input = ""
    @State private var playlistName = ""
    @State private var comments = ""
    @State private var sourceRow: ImportTrack?
    @State private var showingGPTConfiguration = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("让好音乐，回到你的曲库。").font(.system(size: 25, weight: .semibold))
                        Text("从 B 站合集发现歌曲，优先匹配本地，再补齐缺失音轨。").font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    if !model.sessions.isEmpty {
                        Menu {
                            ForEach(model.sessions) { session in Button(session.video.title) { model.session = session } }
                        } label: { Image(systemName: "clock.arrow.circlepath").frame(width: 26, height: 26).contentShape(Rectangle()) }
                        .menuStyle(.borderlessButton).frame(width: 30).help("导入历史")
                    }
                }
                Card {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Picker("输入方式", selection: $plainText) { Text("B 站视频链接").tag(false); Text("纯文本歌单").tag(true) }
                                .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 270)
                            Spacer()
                            Button { showingGPTConfiguration = true } label: {
                                let ready = model.settings.aiEnabled && model.hasAPIKey
                                Label(ready ? "GPT 已就绪 · \(model.settings.model)" : "配置 GPT Key", systemImage: ready ? "checkmark.seal.fill" : "key.fill")
                                    .font(.system(size: 10, weight: .semibold)).lineLimit(1)
                                    .foregroundStyle(.indigo).padding(.horizontal, 10).frame(minWidth: 24, minHeight: 28)
                                    .background(.indigo.opacity(0.10), in: Capsule()).contentShape(Rectangle())
                            }.buttonStyle(.plain).help("打开 GPT API Key 配置")
                        }
                        if plainText {
                            TextField("歌单名称，例如：1992 有哪些好歌", text: $playlistName).textFieldStyle(.roundedBorder)
                            TextEditor(text: $input).font(.system(size: 12, design: .monospaced)).scrollContentBackground(.hidden)
                                .padding(8).frame(height: 108).background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 8))
                                .overlay(alignment: .topLeading) {
                                    if input.isEmpty { Text("00:00 周杰伦 - 晴天\n04:29 邓紫棋 - 光年之外\n或粘贴编号歌单…").font(.system(size: 12, design: .monospaced)).foregroundStyle(.tertiary).padding(13).allowsHitTesting(false) }
                                }
                        } else {
                            TextField("粘贴 bilibili.com/video/BV… 或 b23.tv 短链", text: $input).textFieldStyle(.roundedBorder)
                                .controlSize(.large).onSubmit { analyze() }
                        }
                        DisclosureGroup("补充简介 / 评论中的歌单") {
                            TextEditor(text: $comments).font(.callout).frame(height: 70).padding(6)
                                .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 7))
                        }.font(.caption).foregroundStyle(.secondary)
                        HStack(spacing: 12) {
                            Button(action: analyze) {
                                Label(model.isAnalyzing ? "正在解析…" : "解析歌单", systemImage: "sparkles").padding(.horizontal, 8).frame(minHeight: 26)
                            }.buttonStyle(.borderedProminent).disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.isAnalyzing)
                            if model.isAnalyzing {
                                ProgressView().controlSize(.small)
                                Text(model.analysisDetail).font(.caption).foregroundStyle(.secondary)
                                Button("取消") { model.cancelAnalysis() }.buttonStyle(.bordered)
                            }
                            Spacer(minLength: 0)
                            BinaryStatus(name: "yt-dlp", override: model.settings.ytDLPPath, compact: true)
                            BinaryStatus(name: "ffmpeg", override: model.settings.ffmpegPath, compact: true)
                        }
                        HStack(spacing: 8) {
                            Toggle("自动同步到坚果云", isOn: Binding(
                                get: { model.settings.autoSyncToNutstore }, set: { model.setAutoSyncToNutstore($0) }))
                                .toggleStyle(.switch).controlSize(.mini).font(.caption)
                                .padding(.vertical, 2).frame(minHeight: 28).contentShape(Rectangle())
                            if model.nutstoreSyncCount > 0 {
                                ProgressView().controlSize(.small)
                                Text("\(model.nutstoreSyncCount) 首待同步").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                    }
                }
                if let session = model.session {
                    hero(session)
                    tracklist(session)
                } else {
                    VStack(spacing: 14) {
                        Image(systemName: "waveform.path.badge.plus").font(.system(size: 44, weight: .ultraLight)).foregroundStyle(.indigo.opacity(0.7))
                        Text("从一份歌单开始").font(.title3.weight(.medium))
                        Text("时间轴自动变成独立歌曲。已在本地的音乐会直接关联。\n你的音频与歌单保存在这台 Mac。").font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        Button("试试文字解析") { plainText = true; playlistName = "1992 华语回忆"; input = "1. 周杰伦 - 晴天\n02、《光年之外》邓紫棋\n3）后来 - 刘若英" }.buttonStyle(.bordered)
                        if let folder = model.nutstoreFolder {
                            Button("导入坚果云音乐文件夹") { model.addRoot(folder); model.scan() }.buttonStyle(.borderedProminent)
                        }
                    }.frame(maxWidth: .infinity).padding(.vertical, 35)
                }
            }.padding(24)
        }
        .sheet(item: $sourceRow) { row in SourcePicker(model: model, row: row) }
        .sheet(isPresented: $showingGPTConfiguration) { GPTKeyConfigurationSheet(model: model) }
    }
    func analyze() { model.analyze(input: input, plainText: plainText, name: playlistName, comments: comments) }
    func hero(_ session: ImportSession) -> some View {
        let matched = session.tracks.filter { $0.matchedTrackID != nil }.count
        let sliceable = session.tracks.filter { $0.matchedTrackID == nil && $0.canSlice && $0.canAcquire(from: session.video) }.count
        let context = TracklistParser.inferContext(title: session.video.title, tags: session.video.tags)
        return Card {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top, spacing: 16) {
                    VideoArtwork(url: session.video.thumbnail)
                    VStack(alignment: .leading, spacing: 7) {
                        Text(session.video.title).font(.title3.weight(.semibold)).lineLimit(3).textSelection(.enabled)
                        Text([session.video.uploader.isEmpty ? "文字歌单" : "UP 主 · \(session.video.uploader)", session.video.duration > 0 ? TimeText.format(session.video.duration) : ""].filter { !$0.isEmpty }.joined(separator: "  ·  ")).font(.caption).foregroundStyle(.secondary)
                        HStack(spacing: 6) {
                            if let year = context.year { Pill(text: String(year), color: .indigo) }
                            if let era = context.era { Pill(text: era) }
                            if !context.genre.isEmpty { Pill(text: context.genre, color: .purple) }
                            Pill(text: session.usedAI ? "AI 增强" : "本地解析", color: .indigo)
                        }
                        Text("共 \(session.tracks.count) 首 · 本地已有 \(matched) 首 · 可切分 \(sliceable) 首").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { heroActions }
                    VStack(alignment: .leading, spacing: 8) { heroActions }
                }
            }
        }
    }
    @ViewBuilder var heroActions: some View {
        Button { model.matchLocal(); model.toast = "本地匹配已完成" } label: { Label("一键匹配本地", systemImage: "link") }.buttonStyle(.bordered)
        Button { model.acquireMissing() } label: { Label("切分并补齐缺失", systemImage: "scissors") }.buttonStyle(.borderedProminent).disabled(downloads.isRunning)
        Button { model.syncImportPlaylist(play: true) } label: { Label("生成歌单并播放", systemImage: "play.fill") }.buttonStyle(.bordered)
    }
    func tracklist(_ session: ImportSession) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("歌单工作台").font(.headline)
                Spacer()
                Button("全选") { for i in model.session!.tracks.indices { model.session!.tracks[i].selected = true }; model.save() }.buttonStyle(.bordered)
                Button { model.addImportRow() } label: { Label("添加歌曲", systemImage: "plus") }.buttonStyle(.bordered)
            }
            ScrollView(.horizontal) {
                VStack(spacing: 0) {
                    HStack(spacing: 10) {
                        Text("#").frame(width: 44); Text("歌曲 / 歌手").frame(maxWidth: .infinity, alignment: .leading)
                        Text("开始 → 结束").frame(width: 124); Text("状态").frame(width: 76); Text("操作").frame(width: 120)
                    }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 8).padding(.vertical, 10)
                    Divider()
                    ForEach(Array(session.tracks.enumerated()), id: \.element.id) { index, row in
                        ImportRow(model: model, downloads: downloads, row: model.rowBinding(row), index: index + 1, chooseSource: { sourceRow = row })
                        Divider().opacity(0.5)
                    }
                }.frame(minWidth: 620)
            }
            Text("可编辑曲名、歌手与时间；将本地音频拖到对应行即可关联。无时间的歌曲需先预览确认单曲来源。").font(.caption).foregroundStyle(.tertiary)
        }
    }
}

struct ImportRow: View {
    @ObservedObject var model: AppModel
    @ObservedObject var downloads: DownloadManager
    @Binding var row: ImportTrack
    let index: Int
    var chooseSource: () -> Void
    @State private var startText = ""
    @State private var endText = ""
    @State private var targeted = false
    @FocusState private var timeField: Int?
    var local: Track? { model.tracks.first { $0.id == row.matchedTrackID } }
    var job: DownloadJob? { downloads.jobs.last { $0.importTrackID == row.id } }
    var body: some View {
        HStack(spacing: 10) {
            Toggle("选择 \(row.title)", isOn: $row.selected).labelsHidden().toggleStyle(.checkbox).frame(width: 18)
            Text(String(format: "%02d", index)).font(.system(size: 11, design: .monospaced)).foregroundStyle(.tertiary).frame(width: 16)
            VStack(alignment: .leading, spacing: 4) {
                TextField("歌曲名", text: $row.title).textFieldStyle(.plain).font(.system(size: 12, weight: .medium))
                    .onChange(of: row.title) { _, _ in row.matchedTrackID = nil }
                TextField("歌手", text: $row.artist).textFieldStyle(.plain).font(.system(size: 11)).foregroundStyle(.secondary)
                    .onChange(of: row.artist) { _, _ in row.matchedTrackID = nil }
            }.frame(minWidth: 140, maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 3) {
                TextField("0:00", text: $startText).focused($timeField, equals: 0).onSubmit { _ = commitTimes() }
                Text("–").foregroundStyle(.tertiary)
                TextField("结束", text: $endText).focused($timeField, equals: 1).onSubmit { _ = commitTimes() }
            }.textFieldStyle(.roundedBorder).font(.system(size: 10, design: .monospaced)).frame(width: 124)
            status.frame(width: 76)
            HStack(spacing: 1) {
                if let local {
                    IconButton(symbol: "play.fill", help: "播放本地音频") { model.player.play([local]) }
                } else {
                    IconButton(symbol: "scissors", help: "切分 / 获取音轨") { if commitTimes() { model.acquireMissing(only: row.id) } }.disabled(downloads.isRunning)
                }
                IconButton(symbol: "magnifyingglass", help: "搜索 / 粘贴公开 B 站单曲来源", action: chooseSource)
                IconButton(symbol: "folder.badge.plus", help: "选择本地音频，也可直接拖入") { chooseFile() }
                IconButton(symbol: "trash", help: "删除歌曲") { model.removeImportRow(row.id) }
            }.frame(width: 120)
        }.padding(.horizontal, 8).padding(.vertical, 9).frame(minHeight: 54).contentShape(Rectangle())
            .background(targeted ? Color.accentColor.opacity(0.12) : .clear)
            .dropDestination(for: URL.self) { urls, _ in
                guard let url = urls.first, url.isFileURL else { return false }
                Task { await model.linkLocalFile(url, rowID: row.id) }; return true
            } isTargeted: { targeted = $0 }
            .onAppear(perform: refreshTimes)
            .onChange(of: row.startSeconds) { _, _ in if timeField != 0 { startText = timeString(row.startSeconds) } }
            .onChange(of: row.endSeconds) { _, _ in if timeField != 1 { endText = timeString(row.endSeconds) } }
            .onChange(of: startText) { _, _ in if timeField == 0 { updateLiveTimes() } }
            .onChange(of: endText) { _, _ in if timeField == 1 { updateLiveTimes() } }
    }
    @ViewBuilder var status: some View {
        if let local { Pill(text: "本地 \(local.format)", color: .green) }
        else if let job, [.downloading, .slicing, .waiting].contains(job.state) { Pill(text: "处理中", color: .blue) }
        else if job?.state == .failed { Pill(text: "失败 · 可重试", color: .red).help(job?.detail ?? "") }
        else if job?.state == .completed { Pill(text: "已完成", color: .teal) }
        else if model.invalidTimeRows.contains(row.id) { Pill(text: "更正时间", color: .orange) }
        else if row.canSlice && row.canAcquire(from: model.session?.video ?? VideoInfo(title: "")) { Pill(text: "可切分", color: .indigo) }
        else if row.canSlice { Pill(text: "需来源", color: .orange) }
        else if row.sourceConfirmed { Pill(text: "来源已确认", color: .indigo) }
        else { Pill(text: "待补齐", color: .orange) }
    }
    func refreshTimes() {
        startText = timeString(row.startSeconds); endText = timeString(row.endSeconds)
    }
    func timeString(_ value: Double?) -> String { value.map { TimeText.format($0, fractions: $0 != floor($0)) } ?? "" }
    func updateLiveTimes() {
        let start = startText.isEmpty ? nil : TimeText.parse(startText), end = endText.isEmpty ? nil : TimeText.parse(endText)
        let valid = (startText.isEmpty || start != nil) && (endText.isEmpty || end != nil) && (start == nil || end == nil || end! > start!)
        if valid { model.invalidTimeRows.remove(row.id) } else { model.invalidTimeRows.insert(row.id) }
        var updated = row; updated.startSeconds = start; updated.endSeconds = end; row = updated
    }
    @discardableResult func commitTimes() -> Bool {
        let start = startText.isEmpty ? nil : TimeText.parse(startText), end = endText.isEmpty ? nil : TimeText.parse(endText)
        if (!startText.isEmpty && start == nil) || (!endText.isEmpty && end == nil) || (start != nil && end != nil && end! <= start!) {
            model.notice = UserNotice(title: "时间格式无效", text: "使用 mm:ss 或 hh:mm:ss，结束时间须晚于开始时间。")
            model.invalidTimeRows.insert(row.id); return false
        }
        row.startSeconds = start; row.endSeconds = end
        model.invalidTimeRows.remove(row.id)
        return true
    }
    func chooseFile() {
        let panel = NSOpenPanel(); panel.canChooseDirectories = false; panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url { Task { await model.linkLocalFile(url, rowID: row.id) } }
    }
}

struct SourcePicker: View {
    @ObservedObject var model: AppModel
    let row: ImportTrack
    @Environment(\.dismiss) private var dismiss
    @State private var url = ""
    @State private var preview: VideoInfo?
    @State private var busy = false
    @State private var error = ""
    @State private var task: Task<Void, Never>?
    @State private var keepRange = false
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("选择公开单曲来源").font(.title2.weight(.semibold))
            Text("\(row.artist) · \(row.title)").foregroundStyle(.secondary)
            TextField("粘贴公开 B 站视频链接或 BV 号", text: $url).textFieldStyle(.roundedBorder)
            HStack {
                Button("预览链接") { lookup(search: false) }.disabled(url.isEmpty || busy)
                Button("从 B 站公开搜索") { lookup(search: true) }.disabled(busy)
                if busy { ProgressView().controlSize(.small) }
            }
            if let preview {
                HStack(alignment: .top, spacing: 14) {
                    VideoArtwork(url: preview.thumbnail)
                    VStack(alignment: .leading, spacing: 7) {
                        Text(preview.title).font(.headline)
                        Text("\(preview.uploader) · \(TimeText.format(preview.duration))").font(.caption).foregroundStyle(.secondary)
                        if let link = preview.sourceURL { Link("在浏览器中查看视频 ↗", destination: link).font(.caption) }
                    }
                }
                Text("确认后仅获取这个视频的公开音轨。请核对歌曲与版本。").font(.caption).foregroundStyle(.secondary)
                if row.canSlice { Toggle("保留本行时间范围（\(TimeText.format(row.startSeconds ?? 0)) – \(TimeText.format(row.endSeconds ?? 0))）", isOn: $keepRange).font(.caption) }
            }
            if !error.isEmpty { Text(error).font(.caption).foregroundStyle(.red).textSelection(.enabled) }
            Spacer(minLength: 0)
            HStack {
                Button("取消", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction); Spacer()
                Button("确认来源") {
                    guard let preview else { return }
                    var updated = model.rowBinding(row).wrappedValue
                    updated.sourceURL = preview.sourceURL; updated.sourceConfirmed = true; updated.artworkURL = preview.thumbnail
                    updated.sourceDuration = preview.duration
                    if !keepRange { updated.startSeconds = nil; updated.endSeconds = nil }
                    model.rowBinding(row).wrappedValue = updated; dismiss()
                }.buttonStyle(.borderedProminent).disabled(preview?.sourceURL == nil || busy)
            }
        }.padding(26).frame(width: 540, height: 420)
            .onAppear { keepRange = row.canSlice }
            .onChange(of: url) { _, _ in preview = nil }
            .onDisappear { task?.cancel() }
    }
    func lookup(search: Bool) {
        busy = true; error = ""; preview = nil
        task = Task {
            defer { busy = false }
            do {
                let service = BilibiliService(ytDLPOverride: model.settings.ytDLPPath)
                preview = try await (search ? service.search(artist: row.artist, title: row.title) : service.fetch(url))
            } catch is CancellationError {} catch { self.error = error.localizedDescription }
        }
    }
}
