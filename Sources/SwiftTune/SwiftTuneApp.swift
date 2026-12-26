import SwiftUI
import AppKit
import SwiftTuneCore

extension Notification.Name { static let swiftTuneFocusSearch = Notification.Name("SwiftTune.FocusSearch") }

final class AppDelegate: NSObject, NSApplicationDelegate {
    var model: AppModel?
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model else { return .terminateNow }
        Task { @MainActor in
            model.downloads.cancel(); model.cancelAnalysis(); await model.player.shutdown(); await model.flush()
            NSApplication.shared.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

@main struct SwiftTuneApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var model = AppModel()
    var body: some Scene {
        WindowGroup {
            RootView(model: model, player: model.player, downloads: model.downloads)
                .frame(minWidth: 980, minHeight: 640)
                .tint(.indigo)
                .onAppear {
                    delegate.model = model
                    NSApp.setActivationPolicy(.regular)
                    NSApp.activate(ignoringOtherApps: true)
                    MacUpdater.shared.start()
                }
        }
        .defaultSize(width: 1200, height: 760)
        .windowStyle(.titleBar)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("检查更新…") { MacUpdater.shared.check() }
            }
            CommandGroup(replacing: .newItem) {
                Button("B 站歌单解析") { model.destination = .workbench }.keyboardShortcut("i", modifiers: .command)
                Button("添加音乐文件夹…") { model.chooseFolders() }.keyboardShortcut("o", modifiers: .command)
            }
            CommandMenu("播放") {
                Button("播放 / 暂停") { model.player.toggle() }
                Button("下一首") { model.player.next() }.keyboardShortcut(.rightArrow, modifiers: .command)
                Button("上一首") { model.player.previous() }.keyboardShortcut(.leftArrow, modifiers: .command)
                Divider()
                Button("显示歌词") { model.toggleInspector(.lyrics) }.keyboardShortcut("l", modifiers: .command)
                Button("搜索曲库") { NotificationCenter.default.post(name: .swiftTuneFocusSearch, object: nil) }.keyboardShortcut("f", modifiers: .command)
            }
        }
        Settings { SettingsView(model: model).frame(width: 660, height: 560).tint(.indigo) }
    }
}
