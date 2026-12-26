import SwiftUI
import SwiftTuneCore

struct InspectorView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var player: AudioPlayerEngine
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 3) {
                ForEach(InspectorTab.allCases, id: \.self) { tab in
                    Button { model.inspectorTab = tab } label: {
                        Text(tab.rawValue).font(.system(size: 12, weight: model.inspectorTab == tab ? .semibold : .regular))
                            .foregroundStyle(model.inspectorTab == tab ? .primary : .secondary)
                            .frame(maxWidth: .infinity, minHeight: 28)
                            .background(model.inspectorTab == tab ? Color.primary.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }.padding(12)
            Divider()
            switch model.inspectorTab {
            case .lyrics: lyrics
            case .queue: queue
            case .details: details
            }
        }.background(.background.opacity(0.35))
    }
    var activeLine: Int? { model.lyrics.flatMap { LRCParser.activeIndex(at: player.currentTime, in: $0.lines) } }
    var lyrics: some View {
        VStack(spacing: 0) {
            if let track = player.currentTrack {
                HStack(spacing: 10) {
                    ArtworkView(track: track, size: 36)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(track.metadata.title).font(.headline).lineLimit(1)
                        Text(model.lyrics?.source ?? track.metadata.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if model.isFetchingLyrics { ProgressView().controlSize(.small) }
                    else { IconButton(symbol: "arrow.clockwise", help: "在线匹配歌词") { model.fetchLyrics() } }
                }.padding(18)
                if let lyrics = model.lyrics {
                    if lyrics.lines.isEmpty {
                        ScrollView { Text(lyrics.text).font(.system(size: 15)).lineSpacing(12).foregroundStyle(.secondary).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(22) }
                    } else {
                        ScrollViewReader { proxy in
                            ScrollView {
                                LazyVStack(alignment: .leading, spacing: 18) {
                                    ForEach(Array(lyrics.lines.enumerated()), id: \.element.id) { index, line in
                                        Button { player.seek(to: line.time) } label: {
                                            Text(line.text.isEmpty ? "♪" : line.text)
                                                .font(.system(size: 18, weight: activeLine == index ? .bold : .medium))
                                                .foregroundStyle(activeLine == index ? Color.primary : Color.secondary.opacity(0.55))
                                                .multilineTextAlignment(.leading)
                                                .padding(.vertical, 4).frame(maxWidth: .infinity, minHeight: 28, alignment: .leading).contentShape(Rectangle())
                                        }.buttonStyle(.plain).id(index).help("跳转到 \(TimeText.format(line.time))")
                                    }
                                }.padding(.horizontal, 22).padding(.top, 35).padding(.bottom, 180)
                            }.onChange(of: activeLine) { _, index in
                                if let index { withAnimation(.easeInOut(duration: 0.32)) { proxy.scrollTo(index, anchor: .center) } }
                            }.onAppear { if let activeLine { proxy.scrollTo(activeLine, anchor: .center) } }
                        }
                    }
                    HStack {
                        Text("点击歌词跳转").font(.caption2).foregroundStyle(.tertiary)
                        Spacer()
                        Button("导出 .lrc") {
                            do { try LyricsService(paths: model.paths).exportSidecar(lyrics, for: track); model.toast = "已保存音频旁的 .lrc 文件" }
                            catch { model.report(error) }
                        }.controlSize(.small)
                    }.padding(12)
                } else {
                    Spacer()
                    Image(systemName: "quote.bubble").font(.system(size: 34, weight: .ultraLight)).foregroundStyle(.tertiary)
                    Text("让每一句，都跟得上。").font(.callout).foregroundStyle(.secondary).padding(.top, 12)
                    Button("在线匹配歌词 (LRCLIB)") { model.fetchLyrics() }.buttonStyle(.bordered).padding(.top, 10).disabled(model.isFetchingLyrics)
                    Text("优先使用本地 .lrc 与内嵌歌词").font(.caption2).foregroundStyle(.tertiary).padding(.top, 8)
                    Spacer()
                }
            } else {
                ContentUnavailableView("此刻，听点什么", systemImage: "music.note", description: Text("播放歌曲后，在这里查看同步歌词。"))
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    var queue: some View {
        VStack(spacing: 0) {
            HStack {
                Text("播放队列 · \(player.queue.count)").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Menu {
                    Button("清空待播") { player.clearUpcoming() }
                    Button("清空全部") { player.clearQueue() }
                } label: { Image(systemName: "ellipsis").frame(width: 26, height: 26).contentShape(Rectangle()) }.menuStyle(.borderlessButton).frame(width: 28)
            }.padding(.horizontal, 16).padding(.vertical, 8)
            if player.queue.isEmpty {
                ContentUnavailableView("队列空空如也", systemImage: "list.bullet", description: Text("右键点击歌曲，可以选择下一首播放或加入队列。"))
            } else {
                List {
                    ForEach(Array(player.queue.enumerated()), id: \.offset) { index, track in
                        HStack(spacing: 8) {
                            Button { player.selectQueueIndex(index) } label: {
                                HStack(spacing: 8) {
                                    ArtworkView(track: track, size: 32)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(track.metadata.title).font(.system(size: 12, weight: .medium)).lineLimit(1).foregroundStyle(index == player.currentIndex ? Color.indigo : .primary)
                                        Text(index == player.currentIndex ? "正在播放" : track.metadata.artist).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                                    }.frame(maxWidth: .infinity, alignment: .leading)
                                }.padding(.vertical, 4).frame(minHeight: 40).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            Menu {
                                Button("上移") { player.reorder(from: index, to: max(0, index - 1)) }.disabled(index == 0)
                                Button("下移") { player.reorder(from: index, to: min(player.queue.count, index + 2)) }.disabled(index == player.queue.count - 1)
                                Button("移除") { player.removeFromQueue(at: index) }
                            } label: { Image(systemName: "ellipsis").frame(width: 24, height: 26).contentShape(Rectangle()) }.menuStyle(.borderlessButton).frame(width: 25)
                        }
                    }.onMove { source, destination in if let first = source.first { player.reorder(from: first, to: destination) } }
                }.listStyle(.plain)
            }
        }
    }
    @ViewBuilder var details: some View {
        if let track = model.tracks.first(where: { $0.id == model.selectedTrackID }) ?? player.currentTrack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ArtworkView(track: track, size: 252)
                    HStack(spacing: 5) {
                        Pill(text: track.format, color: .indigo)
                        if track.metadata.sampleRate > 0 { Pill(text: String(format: "%.1f kHz", Double(track.metadata.sampleRate) / 1000)) }
                        if track.metadata.bitDepth > 0 { Pill(text: "\(track.metadata.bitDepth) bit") }
                    }
                    HStack(spacing: 5) {
                        Pill(text: ByteCountFormatter.string(fromByteCount: track.fileSize, countStyle: .file))
                        if track.metadata.bitrate > 0 { Pill(text: "\(track.metadata.bitrate / 1000) kbps") }
                        Pill(text: TimeText.format(track.metadata.duration))
                    }
                    Button { model.openQualityUpgrade(track) } label: {
                        Label("查找更高品质版本…", systemImage: "waveform.badge.magnifyingglass")
                            .frame(maxWidth: .infinity, minHeight: 28).contentShape(Rectangle())
                    }.buttonStyle(.bordered).tint(track.isLossless ? Color.secondary : .indigo)
                    if track.metadata.sourceCodec != nil {
                        Text("源音频：\(track.qualitySummary)。无损封装保留解码结果，不恢复源音频已损失的细节。")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    MetadataFields(model: model, track: track)
                    Text("曲库内的编辑不会改写原音频标签。").font(.caption2).foregroundStyle(.tertiary)
                    Divider()
                    Text(track.url.path).font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(6)
                    Button { model.reveal(track.url) } label: { Label("在访达中显示", systemImage: "folder") }.buttonStyle(.bordered)
                    if let url = track.metadata.storeURL { Link("在 Apple Music / iTunes 查看 ↗", destination: url).font(.caption) }
                    Button("补全歌词与封面") { model.enrich([track]) }.buttonStyle(.bordered).disabled(model.isEnriching)
                    Button { model.syncTrackToNutstore(track) } label: {
                        Label("同步到坚果云", systemImage: "arrow.triangle.2.circlepath")
                    }.buttonStyle(.bordered).disabled(model.isSyncingToNutstore(track))
                }.padding(23)
            }
        } else { ContentUnavailableView("歌曲详情", systemImage: "info.circle", description: Text("选择或播放一首歌曲，查看音质和标签。")) }
    }
}

struct MetadataFields: View {
    @ObservedObject var model: AppModel
    let track: Track
    func field(_ keyPath: WritableKeyPath<AudioMetadata, String>) -> Binding<String> {
        Binding(get: { track.metadata[keyPath: keyPath] }, set: { value in var updated = track.metadata; updated[keyPath: keyPath] = value; model.updateMetadata(track.id, updated) })
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            labeled("歌曲", text: field(\.title)); labeled("歌手", text: field(\.artist)); labeled("专辑", text: field(\.album))
            labeled("年份", text: Binding(get: { track.metadata.year.map(String.init) ?? "" }, set: { value in var updated = track.metadata; updated.year = Int(value); model.updateMetadata(track.id, updated) }))
            labeled("分类", text: field(\.genre))
        }
    }
    func labeled(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            TextField(title, text: text).textFieldStyle(.roundedBorder).font(.callout)
        }
    }
}
