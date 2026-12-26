import SwiftUI
import AppKit
import SwiftTuneCore

struct LibraryView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var player: AudioPlayerEngine
    @State private var group: String?
    @State private var sort = "默认顺序"
    @State private var importTargeted = false
    var destination: Destination { model.destination ?? .all }
    var playlist: Playlist? {
        if case .playlist(let id) = destination { return model.playlists.first { $0.id == id } }; return nil
    }
    var title: String {
        if let group { return group }
        switch destination {
        case .artists: return "歌手"
        case .eras: return "年代与分类"
        case .recent: return "最近添加"
        case .playlist: return playlist?.name ?? "歌单"
        default: return model.search.isEmpty ? "全部歌曲" : "搜索结果"
        }
    }
    var displayed: [Track] {
        var tracks: [Track]
        if let playlist { tracks = playlist.trackIDs.compactMap { id in model.tracks.first { $0.id == id } } }
        else if destination == .recent { tracks = model.tracks.sorted { $0.addedAt > $1.addedAt } }
        else { tracks = model.tracks }
        if let group {
            if destination == .artists { tracks = tracks.filter { ($0.metadata.artist.isEmpty ? "未知歌手" : $0.metadata.artist) == group } }
            else { tracks = tracks.filter { $0.era == group || $0.metadata.genre == group } }
        }
        if !model.search.isEmpty {
            let query = TrackMatcher.normalize(model.search)
            tracks = tracks.filter { TrackMatcher.normalize($0.metadata.title + $0.metadata.artist + $0.metadata.album).contains(query) }
        }
        switch sort {
        case "歌曲名称": tracks.sort { $0.metadata.title.localizedStandardCompare($1.metadata.title) == .orderedAscending }
        case "歌手": tracks.sort { $0.metadata.artist.localizedStandardCompare($1.metadata.artist) == .orderedAscending }
        case "专辑": tracks.sort { $0.metadata.album.localizedStandardCompare($1.metadata.album) == .orderedAscending }
        case "时长": tracks.sort { $0.metadata.duration < $1.metadata.duration }
        default: break
        }
        return tracks
    }
    var showingGroups: Bool { group == nil && [.artists, .eras].contains(destination) && model.search.isEmpty }
    var groups: [(String, [Track])] {
        if destination == .artists {
            return Dictionary(grouping: model.tracks) { $0.metadata.artist.isEmpty ? "未知歌手" : $0.metadata.artist }.sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
        }
        let eras = Dictionary(grouping: model.tracks, by: \.era)
        let genres = Dictionary(grouping: model.tracks.filter { !$0.metadata.genre.isEmpty }, by: { $0.metadata.genre })
        return eras.merging(genres, uniquingKeysWith: { first, _ in first }).sorted { $0.key > $1.key }
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                if model.tracks.isEmpty {
                    emptyLibrary
                } else if showingGroups {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 145, maximum: 200))], alignment: .leading, spacing: 18) {
                        ForEach(groups, id: \.0) { name, tracks in
                            Button { group = name } label: {
                                VStack(alignment: .leading, spacing: 9) {
                                    ArtworkView(track: tracks.first, size: 128)
                                    Text(name).font(.headline).lineLimit(1)
                                    Text("\(tracks.count) 首歌曲").font(.caption).foregroundStyle(.secondary)
                                }.padding(10).frame(maxWidth: .infinity, minHeight: 176, alignment: .leading).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                } else if displayed.isEmpty {
                    ContentUnavailableView(model.search.isEmpty ? "歌单还是空的" : "没有匹配的歌曲", systemImage: "music.note", description: Text(model.search.isEmpty ? "在歌曲的右键菜单中添加到这份歌单。" : "试试歌曲名、歌手或专辑名。"))
                        .frame(maxWidth: .infinity).padding(.vertical, 50)
                } else {
                    tracklist
                }
            }.padding(24)
        }.background(importTargeted ? Color.accentColor.opacity(0.07) : .clear)
            .dropDestination(for: URL.self) { urls, _ in
                let files = urls.filter { $0.isFileURL && LibraryScanner.supportedExtensions.contains($0.pathExtension.lowercased()) }
                guard !files.isEmpty else { return false }
                model.importFiles(files, to: playlist?.id); return true
            } isTargeted: { importTargeted = $0 }
            .onChange(of: destination) { _, _ in group = nil }
    }
    var header: some View {
        VStack(alignment: .leading, spacing: 20) {
            if group != nil {
                Button { group = nil } label: { Label("返回全部分类", systemImage: "chevron.left") }.buttonStyle(.bordered)
            }
            HStack(spacing: 20) {
                let tracks = displayed
                LazyVGrid(columns: [GridItem(.fixed(46), spacing: 3), GridItem(.fixed(46), spacing: 3)], spacing: 3) {
                    ForEach(0..<4) { index in ArtworkView(track: index < tracks.count ? tracks[index] : nil, size: 46) }
                }.frame(width: 95, height: 95).clipShape(RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 7) {
                    Text(playlist?.sourceURL == nil ? "你的音乐 · 本地珍藏" : "BILIBILI COLLECTION").font(.system(size: 10, weight: .semibold, design: .monospaced)).foregroundStyle(.indigo)
                    Text(title).font(.system(size: 30, weight: .bold)).lineLimit(2)
                    let hours = tracks.reduce(0) { $0 + $1.metadata.duration } / 3600
                    let lossless = tracks.isEmpty ? 0 : Int(Double(tracks.filter(\.isLossless).count) / Double(tracks.count) * 100)
                    Text("\(tracks.count) 首 · \(hours, specifier: "%.1f") 小时 · \(lossless)% 无损").font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                IconButton(symbol: "plus", help: "添加本地音频…") { model.chooseAudioFiles(to: playlist?.id) }
            }
            HStack(spacing: 8) {
                Button { player.play(displayed) } label: { Label("播放全部", systemImage: "play.fill") }.buttonStyle(.borderedProminent).disabled(displayed.isEmpty)
                Button {
                    if !displayed.isEmpty { player.play(displayed, index: Int.random(in: displayed.indices), shuffle: true) }
                } label: { Label("随机播放", systemImage: "shuffle") }.buttonStyle(.bordered).disabled(displayed.isEmpty)
                Menu {
                    Button("补全这份列表的歌词与封面（\(displayed.count) 首）") { model.enrich(displayed) }
                    Button("只补全缺少封面的歌曲") { model.enrich(displayed.filter { $0.metadata.artworkPath == nil }) }
                } label: { Label(model.isEnriching ? "正在补全…" : "补全歌词封面", systemImage: "sparkles") }.fixedSize().disabled(model.isEnriching || displayed.isEmpty)
                Spacer(minLength: 0)
            }
        }
    }
    var emptyLibrary: some View {
        VStack(spacing: 16) {
            Image(systemName: "opticaldisc").font(.system(size: 54, weight: .ultraLight)).foregroundStyle(.indigo.opacity(0.7))
            Text("为你的音乐，留一个安静的地方。").font(.title3.weight(.medium))
            Text("添加本地音乐文件夹。支持 FLAC、M4A、MP3、WAV 等格式。\n原文件保留在原处，曲库只记录索引。").font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("添加音乐文件夹…") { model.chooseFolders() }.buttonStyle(.borderedProminent)
            if let folder = model.nutstoreFolder { Button("导入坚果云音乐文件夹") { model.addRoot(folder); model.scan() }.buttonStyle(.bordered) }
            if model.isScanning { ProgressView(model.scanDetail).font(.caption) }
        }.frame(maxWidth: .infinity).padding(.vertical, 50)
    }
    var tracklist: some View {
        let tracks = displayed
        return VStack(spacing: 0) {
            HStack {
                Text("\(tracks.count) 首歌曲").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Picker("排序", selection: $sort) {
                    ForEach(["默认顺序", "歌曲名称", "歌手", "专辑", "时长"], id: \.self) { Text($0) }
                }.labelsHidden().frame(width: 110).controlSize(.small)
            }.padding(.bottom, 10)
            Divider()
            LazyVStack(spacing: 0) {
                ForEach(Array(tracks.enumerated()), id: \.offset) { index, track in
                    HStack(spacing: 12) {
                        ZStack {
                            if player.currentTrack?.id == track.id && player.isPlaying { Image(systemName: "waveform").foregroundStyle(.indigo).symbolEffect(.variableColor.iterative) }
                            else { Text(String(index + 1)).foregroundStyle(.tertiary) }
                        }.font(.system(size: 11, design: .monospaced)).frame(width: 22)
                        ArtworkView(track: track, size: 36)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(track.metadata.title).font(.system(size: 12, weight: .medium)).foregroundStyle(player.currentTrack?.id == track.id ? Color.indigo : .primary).lineLimit(1)
                            Text(track.metadata.artist.isEmpty ? "未知歌手" : track.metadata.artist).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                        }.frame(minWidth: 100, maxWidth: .infinity, alignment: .leading)
                        if !model.inspectorVisible { Text(track.metadata.album).font(.caption).foregroundStyle(.secondary).lineLimit(1).frame(width: 130, alignment: .leading) }
                        Pill(text: track.format, color: track.isLossless ? .indigo : .secondary)
                        Text(TimeText.format(track.metadata.duration)).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).frame(width: 42, alignment: .trailing)
                    }.padding(.horizontal, 6).padding(.vertical, 6).frame(minHeight: 48).contentShape(Rectangle())
                        .background(model.selectedTrackID == track.id ? Color.accentColor.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: 6))
                        .onTapGesture(count: 2) { player.play(tracks, index: index) }
                        .onTapGesture { model.selectedTrackID = track.id }
                        .contextMenu { trackMenu(track, index: index, tracks: tracks) }
                        .accessibilityElement(children: .combine).accessibilityLabel("\(track.metadata.title)，\(track.metadata.artist)，\(track.format)")
                        .accessibilityAction(named: "播放") { player.play(tracks, index: index) }
                    Divider().padding(.leading, 78).opacity(0.45)
                }
            }
        }
    }
    @ViewBuilder func trackMenu(_ track: Track, index: Int, tracks: [Track]) -> some View {
        Button("立即播放") { player.play(tracks, index: index) }
        Button("下一首播放") { player.playNext(track) }
        Button("加入队列") { player.appendToQueue(track) }
        Menu("添加到歌单") {
            ForEach(model.playlists) { playlist in Button(playlist.name) { model.add(track, to: playlist.id) } }
        }
        if let playlist { Button("从歌单移除") { model.remove(track, from: playlist.id) } }
        Divider()
        Button("查找更高品质版本…") { model.openQualityUpgrade(track) }
        Button("补全歌词与封面") { model.enrich([track]) }
        Button("同步到坚果云") { model.syncTrackToNutstore(track, playlistName: playlist?.name) }
            .disabled(model.isSyncingToNutstore(track))
        Button("显示详情") { model.selectedTrackID = track.id; model.inspectorTab = .details; model.inspectorVisible = true }
        Button("在访达中显示") { model.reveal(track.url) }
    }
}
