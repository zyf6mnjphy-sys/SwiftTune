import SwiftUI
import AppKit
import SwiftTuneCore

struct SettingsView: View {
    @ObservedObject var model: AppModel
    var body: some View {
        TabView {
            Form {
                Section("音乐文件夹") {
                    ForEach(model.roots) { root in
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(root.url.lastPathComponent).font(.callout)
                                Text(root.url.path).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            }
                            Spacer()
                            IconButton(symbol: "minus.circle", help: "移除曲库文件夹，保留原文件") { model.removeRoot(root.id) }.disabled(model.isScanning)
                        }
                    }
                    HStack {
                        Button("添加文件夹…") { model.chooseFolders() }
                        Button("重新扫描") { model.scan() }.disabled(model.isScanning || model.roots.isEmpty)
                        if model.isScanning { ProgressView().controlSize(.small) }
                    }
                    if model.isScanning { Text(model.scanDetail).font(.caption).foregroundStyle(.secondary) }
                }
                Section("获取与存储") {
                    HStack {
                        TextField("输出目录", text: $model.settings.outputRoot)
                        Button("选择…") { chooseOutput() }
                    }
                    Picker("音频格式", selection: $model.settings.outputFormat) { ForEach(OutputFormat.allCases, id: \.self) { Text($0.label).tag($0) } }
                    Stepper("同时处理：\(model.settings.maxConcurrentJobs) 项", value: $model.settings.maxConcurrentJobs, in: 1...3)
                    Text("FLAC 是无损封装，来源音质决定最终音质。原始下载缓存在应用支持目录，方便重复切分。").font(.caption).foregroundStyle(.secondary)
                    Button("清理下载缓存") {
                        do {
                            try FileManager.default.removeItem(at: model.paths.sessionsCache); try model.paths.prepare(); model.toast = "下载缓存已清理"
                        } catch { model.report(error) }
                    }.disabled(model.downloads.isRunning)
                }
                Section("坚果云自动同步") {
                    Toggle("添加音乐后自动同步到坚果云文件夹", isOn: Binding(
                        get: { model.settings.autoSyncToNutstore }, set: { model.setAutoSyncToNutstore($0) }))
                        .frame(minHeight: 28).contentShape(Rectangle())
                    HStack {
                        TextField("坚果云音乐文件夹", text: $model.settings.nutstoreSyncFolder,
                                  prompt: Text("留空自动检测 ~/Nutstore Files/音乐"))
                        Button("选择…") { _ = model.chooseNutstoreFolder() }
                    }
                    NutstoreFolderStatus(settings: model.settings)
                    if model.settings.nutstoreSyncFolder.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                       let folder = model.defaultNutstoreFolder {
                        Button("使用默认坚果云音乐目录") { model.settings.nutstoreSyncFolder = folder.path; model.save() }
                    }
                    Toggle("按歌单分目录存放（关闭则平铺）", isOn: $model.settings.nutstoreSyncPreserveSubfolders)
                        .frame(minHeight: 28).contentShape(Rectangle())
                    Text("音频与同名 .lrc 先写入隐藏临时文件，再原子移入目标目录。相同内容跳过，重名内容不同则自动编号，保留已有文件。仅影响之后主动添加的音乐；云端上传由坚果云客户端完成。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("应用数据") {
                    HStack { Text("JSON 曲库、歌单、导入历史与歌词封面").font(.caption).foregroundStyle(.secondary); Spacer(); Button("在访达中显示") { model.reveal(model.paths.root) } }
                }
            }.formStyle(.grouped).tabItem { Label("曲库与存储", systemImage: "folder") }
            Form {
                Section("OpenAI / GPT API 配置") {
                    Toggle("使用 OpenAI 兼容接口增强歌单解析", isOn: $model.settings.aiEnabled)
                    Text("未配置时使用本地解析。启用后会发送视频标题、简介、章节和你补充的文本。").font(.caption).foregroundStyle(.secondary)
                    GPTKeyEditor(model: model)
                }
            }.formStyle(.grouped).tabItem { Label("AI 解析", systemImage: "sparkles") }
            Form {
                Section("公开音频工具") {
                    BinaryStatus(name: "yt-dlp", override: model.settings.ytDLPPath)
                    TextField("yt-dlp 自定义路径（可留空）", text: $model.settings.ytDLPPath)
                    BinaryStatus(name: "ffmpeg", override: model.settings.ffmpegPath)
                    TextField("ffmpeg 自定义路径（可留空）", text: $model.settings.ffmpegPath)
                    Text("自动检查 Homebrew、/usr/local/bin、/usr/bin 与 PATH。").font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Text("brew install yt-dlp ffmpeg").font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                        Spacer()
                        Button("复制命令") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString("brew install yt-dlp ffmpeg", forType: .string) }
                    }
                    Text("仅处理合法可访问的公开 B 站媒体，不支持会员或 DRM 内容。").font(.caption).foregroundStyle(.secondary)
                }
            }.formStyle(.grouped).tabItem { Label("工具", systemImage: "wrench.and.screwdriver") }
        }.padding(10).onChange(of: model.settings) { _, _ in model.save() }
    }
    func chooseOutput() {
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url { model.settings.outputRoot = url.path }
    }
}

struct NutstoreFolderStatus: View {
    let settings: AppSettings
    var body: some View {
        let result = Result { try NutstoreSyncService().resolveDirectory(settings: settings) }
        HStack(spacing: 7) {
            switch result {
            case .success(let url):
                Circle().fill(.green).frame(width: 6, height: 6)
                Text("可同步 · \(url.path)").lineLimit(1).truncationMode(.middle)
            case .failure(let error):
                Circle().fill(.orange).frame(width: 6, height: 6)
                Text(error.localizedDescription).fixedSize(horizontal: false, vertical: true)
            }
        }.font(.caption).foregroundStyle(.secondary)
    }
}
