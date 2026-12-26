import SwiftUI
import SwiftTuneCore

struct NowPlayingBar: View {
    @ObservedObject var model: AppModel
    @ObservedObject var player: AudioPlayerEngine
    var body: some View {
        HStack(spacing: 20) {
            HStack(spacing: 10) {
                ArtworkView(track: player.currentTrack, size: 48)
                VStack(alignment: .leading, spacing: 4) {
                    Text(player.currentTrack?.metadata.title ?? "SwiftTune").font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    HStack(spacing: 5) {
                        Text(player.currentTrack?.metadata.artist ?? "音乐，纯粹一点。").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        if let track = player.currentTrack { Pill(text: track.format, color: track.isLossless ? .indigo : .secondary) }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(width: 235)
            VStack(spacing: 4) {
                HStack(spacing: 16) {
                    IconButton(symbol: "shuffle", help: "随机播放", active: player.mode == .shuffle) { player.setMode(player.mode == .shuffle ? .sequential : .shuffle) }
                    IconButton(symbol: "backward.end.fill", help: "上一首 ⌘←") { player.previous() }
                    Button { player.toggle() } label: {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white).frame(width: 32, height: 32).background(.indigo, in: Circle()).contentShape(Rectangle())
                    }.buttonStyle(.plain).help("播放 / 暂停 Space").accessibilityLabel(player.isPlaying ? "暂停" : "播放")
                    IconButton(symbol: "forward.end.fill", help: "下一首 ⌘→") { player.next() }
                    IconButton(symbol: player.mode == .repeatOne ? "repeat.1" : "repeat", help: player.mode.label, active: [.repeatAll, .repeatOne].contains(player.mode)) {
                        player.setMode(player.mode == .repeatAll ? .repeatOne : player.mode == .repeatOne ? .sequential : .repeatAll)
                    }
                }
                HStack(spacing: 8) {
                    Text(TimeText.format(player.currentTime)).frame(width: 42, alignment: .trailing)
                    Slider(value: Binding(get: { player.currentTime }, set: { player.seek(to: $0) }), in: 0...max(1, player.duration)).controlSize(.mini).disabled(player.currentTrack == nil).accessibilityLabel("播放进度")
                    Text(TimeText.format(player.duration)).frame(width: 42, alignment: .leading)
                }.font(.system(size: 9, design: .monospaced)).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity)
            HStack(spacing: 5) {
                Menu {
                    ForEach([Float(0.75), 1, 1.25, 1.5], id: \.self) { rate in Button("\(rate.formatted())×") { player.rate = rate } }
                } label: { Text("\(player.rate.formatted())×").font(.system(size: 10, design: .monospaced)).frame(minWidth: 28, minHeight: 26).contentShape(Rectangle()) }.menuStyle(.borderlessButton).frame(width: 40)
                IconButton(symbol: player.muted ? "speaker.slash.fill" : "speaker.wave.2.fill", help: "静音", active: player.muted) { player.muted.toggle() }
                Slider(value: $player.volume, in: 0...1).frame(width: 68).controlSize(.mini).accessibilityLabel("音量")
                IconButton(symbol: "quote.bubble", help: "歌词 ⌘L", active: model.inspectorVisible && model.inspectorTab == .lyrics) { model.toggleInspector(.lyrics) }
                IconButton(symbol: "list.bullet", help: "播放队列", active: model.inspectorVisible && model.inspectorTab == .queue) { model.toggleInspector(.queue) }
            }.frame(width: 245)
        }.padding(.horizontal, 20).frame(height: 78).background(.ultraThinMaterial)
    }
}
