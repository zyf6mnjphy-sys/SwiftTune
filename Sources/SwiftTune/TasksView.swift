import SwiftUI
import SwiftTuneCore

struct TasksView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var downloads: DownloadManager
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("任务队列").font(.system(size: 28, weight: .bold))
                        Text(downloads.isRunning ? "\(downloads.activeCount) 项任务进行中 · 同视频共用音频缓存" : "获取、切分与入库，都在这里。").font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if downloads.isRunning { Button("取消全部", role: .destructive) { downloads.cancel() }.buttonStyle(.bordered) }
                    Button("清除已结束") { downloads.clearFinished() }.buttonStyle(.bordered)
                }
                if downloads.jobs.isEmpty {
                    ContentUnavailableView("所有音乐，准备就绪", systemImage: "checkmark.circle", description: Text("在 B 站歌单解析中选择缺失歌曲，开始获取音轨。"))
                        .frame(maxWidth: .infinity).padding(.vertical, 70)
                }
                ForEach(downloads.jobs) { job in
                    Card {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Image(systemName: symbol(job.state)).foregroundStyle(color(job.state))
                                Text(job.title).font(.headline); Spacer()
                                Pill(text: label(job.state), color: color(job.state))
                                if let output = job.output { IconButton(symbol: "folder", help: "在访达中显示") { model.reveal(output) } }
                            }
                            if [.waiting, .downloading, .slicing].contains(job.state) { ProgressView(value: job.progress) }
                            Text(job.detail).font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary).lineLimit(5).textSelection(.enabled)
                        }
                    }
                }
            }.padding(24)
        }
    }
    func label(_ state: JobState) -> String {
        switch state { case .waiting: return "等待"; case .downloading: return "下载中"; case .slicing: return "切分中"; case .completed: return "已完成"; case .failed: return "失败"; case .cancelled: return "已取消" }
    }
    func color(_ state: JobState) -> Color {
        switch state { case .completed: return .teal; case .failed: return .red; case .cancelled, .waiting: return .secondary; default: return .indigo }
    }
    func symbol(_ state: JobState) -> String {
        switch state { case .completed: return "checkmark.circle.fill"; case .failed: return "exclamationmark.circle"; case .slicing: return "scissors"; case .cancelled: return "xmark.circle"; default: return "arrow.down.circle" }
    }
}
