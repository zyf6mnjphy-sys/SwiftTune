import SwiftUI
import AppKit
import SwiftTuneCore

struct RootView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var player: AudioPlayerEngine
    @ObservedObject var downloads: DownloadManager
    @State private var eventMonitor: Any?
    @State private var newPlaylist = false
    @State private var playbackWindow = PlaybackWindowReference()
    @FocusState private var searchFocused: Bool
    var body: some View {
        VStack(spacing: 0) {
            NavigationSplitView {
                sidebar.navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 260)
            } detail: {
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        content.frame(maxWidth: .infinity, maxHeight: .infinity)
                        if !model.toast.isEmpty {
                            HStack {
                                Image(systemName: "info.circle"); Text(model.toast).font(.caption).lineLimit(2)
                                Spacer(); IconButton(symbol: "xmark", help: "关闭提示") { model.toast = "" }
                            }.foregroundStyle(.secondary).padding(.horizontal, 18).padding(.vertical, 5)
                                .background(.quaternary.opacity(0.35))
                        }
                    }.frame(minWidth: 400)
                    if model.inspectorVisible {
                        Divider()
                        InspectorView(model: model, player: player).frame(width: 300)
                    }
                }.background(Color(nsColor: .windowBackgroundColor))
                    .toolbar {
                        ToolbarItemGroup(placement: .primaryAction) {
                            if model.isScanning { ProgressView().controlSize(.small).help(model.scanDetail) }
                            IconButton(symbol: "folder.badge.plus", help: "添加音乐文件夹") { model.chooseFolders() }
                            IconButton(symbol: "sidebar.right", help: "显示 / 隐藏检查器", active: model.inspectorVisible) { model.inspectorVisible.toggle() }
                        }
                    }
            }
            Divider()
            NowPlayingBar(model: model, player: player)
        }
        .background(PlaybackWindowReader { playbackWindow.window = $0 })
        .alert(model.notice?.title ?? "", isPresented: model.noticePresentation, presenting: model.notice) { _ in
            Button("好", role: .cancel) { model.notice = nil }.keyboardShortcut(.cancelAction)
        } message: { notice in Text(notice.text) }
        .sheet(isPresented: $newPlaylist) { NewPlaylistSheet { model.createPlaylist($0) } }
        .sheet(item: $model.qualityUpgrade) { controller in QualityUpgradeSheet(controller: controller) }
        .onReceive(NotificationCenter.default.publisher(for: .swiftTuneFocusSearch)) { _ in searchFocused = true }
        .onChange(of: player.currentTrack?.id) { _, _ in model.loadLyrics(for: player.currentTrack) }
        .onReceive(player.$error) { value in if let value { model.notice = UserNotice(title: "播放失败", text: value) } }
        .onAppear { installSpacebar() }
        .onDisappear { if let eventMonitor { NSEvent.removeMonitor(eventMonitor) }; eventMonitor = nil }
    }
    @ViewBuilder var content: some View {
        switch model.destination ?? .all {
        case .workbench: WorkbenchView(model: model, downloads: downloads)
        case .tasks: TasksView(model: model, downloads: downloads)
        default: LibraryView(model: model, player: player)
        }
    }
    var sidebar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundStyle(.tertiary)
                TextField("搜索音乐  ⌘F", text: $model.search).textFieldStyle(.plain).focused($searchFocused)
                    .onChange(of: model.search) { _, value in if !value.isEmpty { model.destination = .all } }
            }.padding(9).frame(minHeight: 30).background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 7)).padding(12)
            List(selection: $model.destination) {
                Section("AI 发现") {
                    nav("B 站歌单解析", symbol: "sparkles.tv", destination: .workbench)
                    nav("任务队列", symbol: "arrow.down.circle", destination: .tasks, badge: downloads.activeCount > 0 ? String(downloads.activeCount) : nil)
                }
                Section("曲库") {
                    nav("全部歌曲", symbol: "music.note.list", destination: .all, badge: String(model.tracks.count))
                    nav("歌手", symbol: "person.2", destination: .artists)
                    nav("年代与分类", symbol: "square.grid.2x2", destination: .eras)
                    nav("最近添加", symbol: "clock", destination: .recent)
                }
                Section {
                    ForEach(model.playlists) { playlist in
                        nav(playlist.name, symbol: playlist.sourceURL == nil ? "music.note" : "play.rectangle", destination: .playlist(playlist.id))
                            .contextMenu {
                                Button("删除歌单", role: .destructive) {
                                    model.playlists.removeAll { $0.id == playlist.id }; model.destination = .all; model.save()
                                }
                            }
                    }
                    Button { newPlaylist = true } label: {
                        Label("新建歌单", systemImage: "plus").font(.callout).foregroundStyle(.secondary)
                            .padding(.vertical, 4).frame(maxWidth: .infinity, minHeight: 28, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                } header: { Text("歌单") }
            }.listStyle(.sidebar)
            Divider().padding(.horizontal, 12)
            HStack(spacing: 6) {
                Image(systemName: "folder").font(.caption)
                Text(model.roots.isEmpty ? "添加你的音乐文件夹" : "\(model.roots.count) 个音乐文件夹").font(.caption).lineLimit(1)
                Spacer(minLength: 0)
                SettingsLink { Image(systemName: "gearshape").frame(width: 26, height: 26).contentShape(Rectangle()) }.buttonStyle(.plain).help("设置")
            }.foregroundStyle(.secondary).padding(12)
        }
    }
    func nav(_ title: String, symbol: String, destination: Destination, badge: String? = nil) -> some View {
        NavigationLink(value: destination) {
            HStack(spacing: 9) {
                Image(systemName: symbol).frame(width: 18).foregroundStyle(model.destination == destination ? .primary : .secondary)
                Text(title).lineLimit(1)
                Spacer(minLength: 0)
                if let badge { Text(badge).font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary) }
            }.padding(.vertical, 4).frame(minHeight: 28).contentShape(Rectangle())
        }
    }
    func installSpacebar() {
        guard eventMonitor == nil else { return }
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.keyCode == 49, !event.isARepeat,
                  event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
                  let window = NSApp.keyWindow,
                  PlaybackKeyboardPolicy.allowsSpace(
                    isPlayerWindow: window === playbackWindow.window && event.window === window,
                    hasModalWindow: NSApp.modalWindow != nil || newPlaylist || model.qualityUpgrade != nil,
                    hasAttachedSheet: window.attachedSheet != nil,
                    isSheet: window.sheetParent != nil,
                    isEditingText: window.firstResponder is NSTextView || window.firstResponder is NSTextField,
                    hasNotice: model.notice != nil) else { return event }
            player.toggle(); return nil
        }
    }
}

enum PlaybackKeyboardPolicy {
    static func allowsSpace(isPlayerWindow: Bool, hasModalWindow: Bool, hasAttachedSheet: Bool,
                            isSheet: Bool, isEditingText: Bool, hasNotice: Bool) -> Bool {
        isPlayerWindow && !hasModalWindow && !hasAttachedSheet && !isSheet && !isEditingText && !hasNotice
    }
}
private final class PlaybackWindowReference { weak var window: NSWindow? }
private struct PlaybackWindowReader: NSViewRepresentable {
    var changed: (NSWindow?) -> Void
    func makeNSView(context: Context) -> WindowView { WindowView(changed: changed) }
    func updateNSView(_ view: WindowView, context: Context) { view.changed = changed }
    final class WindowView: NSView {
        var changed: (NSWindow?) -> Void
        init(changed: @escaping (NSWindow?) -> Void) { self.changed = changed; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); changed(window) }
    }
}
private struct NewPlaylistSheet: View {
    var create: (String) -> Void
    @State private var name = ""
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("新建歌单").font(.title2.weight(.semibold))
            TextField("歌单名称", text: $name).textFieldStyle(.roundedBorder).controlSize(.large).focused($focused).onSubmit(confirm)
            HStack {
                Button(role: .cancel) { dismiss() } label: { Text("取消").frame(minWidth: 60, minHeight: 28).contentShape(Rectangle()) }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button(action: confirm) { Text("创建").frame(minWidth: 60, minHeight: 28).contentShape(Rectangle()) }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(24).frame(width: 360).onAppear { focused = true }.onExitCommand { dismiss() }
    }
    func confirm() {
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }; name = ""; create(value); dismiss()
    }
}
