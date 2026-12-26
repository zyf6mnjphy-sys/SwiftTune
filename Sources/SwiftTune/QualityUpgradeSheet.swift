import SwiftUI
import SwiftTuneCore

struct QualityUpgradeSheet: View {
    @ObservedObject var controller: QualityUpgradeController
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(20)
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    TextField("输入关键词，或粘贴公开音频 / 视频链接（YouTube / B 站 / Bandcamp / FLAC 直链）", text: $controller.query).textFieldStyle(.roundedBorder)
                        .onSubmit { controller.search() }.accessibilityLabel("音质版本搜索关键词")
                    Button("搜索") { controller.search() }.disabled(controller.isBusy || controller.replaced)
                }
                HStack(spacing: 6) {
                    ForEach(AudioCandidateSource.searchable) { source in
                        Button { controller.toggleSource(source) } label: {
                            HStack(spacing: 5) {
                                Image(systemName: controller.enabledSources.contains(source) ? "checkmark.circle.fill" : "circle")
                                Text(source.label)
                            }.font(.system(size: 11, weight: .medium)).padding(.horizontal, 9).padding(.vertical, 4).frame(minHeight: 28)
                                .foregroundStyle(controller.enabledSources.contains(source) ? source.color : .secondary)
                                .background(source.color.opacity(controller.enabledSources.contains(source) ? 0.12 : 0.03), in: RoundedRectangle(cornerRadius: 7))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).disabled(controller.isBusy || controller.replaced)
                            .accessibilityLabel("\(source.label) \(controller.enabledSources.contains(source) ? "已启用" : "已关闭")")
                    }
                    Spacer(minLength: 0)
                }
                HStack {
                    Button("寻找其他版本（换一批）") { controller.search(nextBatch: true) }
                    Button("导入本地文件对比…") { controller.importLocalFile() }
                    Spacer(minLength: 0)
                    if controller.isBusy { ProgressView().controlSize(.small) }
                    Picker("候选排序", selection: $controller.sortOrder) {
                        ForEach(QualitySortOrder.allCases, id: \.self) { order in
                            Text(order.rawValue).tag(order)
                        }
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 184)
                    .accessibilityLabel("候选排序")
                    .help("音质优先会将无损版本排在前面，有损版本按码率从高到低排列。匹配度优先会先比较歌名、歌手和时长。")
                }.controlSize(.small).disabled(controller.isBusy || controller.replaced)
                if !controller.sourceStatuses.isEmpty {
                    HStack(spacing: 5) {
                        ForEach(controller.sourceStatuses) { status in
                            Pill(text: status.label, color: status.warning == nil ? status.source.color : .secondary)
                        }
                    }.accessibilityElement(children: .combine)
                } else {
                    Text("多来源并行 · 排除无关与已看结果 · 保留源编码，不把有损音频伪装成 FLAC").font(.caption2).foregroundStyle(.secondary)
                }
            }.padding(.horizontal, 20).padding(.vertical, 12)
            Divider()
            ScrollView {
                LazyVStack(spacing: 0) {
                    let rows = controller.visibleCandidates
                    if rows.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "waveform.badge.magnifyingglass").font(.system(size: 28, weight: .light)).foregroundStyle(.indigo)
                            Text(controller.isSearching ? "正在并行搜索公开来源…" : "搜索其他版本、粘贴链接，或导入本地 / NAS 音频").font(.callout).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, minHeight: 130)
                    }
                    ForEach(rows) { candidate in candidateRow(candidate) }
                }.padding(.horizontal, 20)
            }.frame(maxHeight: .infinity)
            if !controller.progress.isEmpty {
                Text(controller.progress).font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                    .lineLimit(1).padding(.horizontal, 20).padding(.vertical, 6)
            }
            if !controller.error.isEmpty || !controller.message.isEmpty {
                Label(controller.error.isEmpty ? controller.message : controller.error, systemImage: controller.error.isEmpty ? "info.circle" : "exclamationmark.circle")
                    .font(.caption).foregroundStyle(controller.error.isEmpty ? Color.secondary : .red)
                    .lineLimit(3).textSelection(.enabled).padding(.horizontal, 20).padding(.vertical, 8)
            }
            Divider()
            auditionBar.padding(16)
        }.frame(width: 740, height: 620).background(Color(nsColor: .windowBackgroundColor))
            .onDisappear { controller.close() }.onExitCommand { controller.close(); dismiss() }
    }
    var header: some View {
        HStack(spacing: 14) {
            ArtworkView(track: controller.original, size: 58)
            VStack(alignment: .leading, spacing: 5) {
                Text("查找更高品质版本").font(.headline)
                Text(controller.original.metadata.title + " · " + controller.original.metadata.artist).font(.callout).lineLimit(1)
                Text(controller.original.qualitySummary + " · " + ByteCountFormatter.string(fromByteCount: controller.original.fileSize, countStyle: .file))
                    .font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            Button("试听当前版本") { controller.playOriginal() }
                .controlSize(.small).disabled(controller.isReplacing || controller.replaced)
        }
    }
    func candidateRow(_ row: QualityCandidate) -> some View {
        let skipped = row.status == .skipped
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 10) {
                Image(systemName: row.sourceURL.isFileURL ? "music.note" : "play.rectangle").foregroundStyle(.secondary).frame(width: 24)
                VStack(alignment: .leading, spacing: 4) {
                    Text(row.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                    Text(row.uploader.isEmpty ? row.source.label : row.uploader).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }.frame(maxWidth: .infinity, alignment: .leading)
                if case .downloading = row.status { ProgressView().controlSize(.small) }
                else if skipped { Text("已跳过").font(.caption).foregroundStyle(.tertiary) }
                else {
                    Button(row.preview == nil ? "下载并试听" : "试听候选") { controller.prepare(row) }
                        .controlSize(.small).disabled(controller.isBusy || controller.replaced)
                    IconButton(symbol: "forward.end", help: "跳过此版本") { controller.skip(row) }
                        .disabled(controller.isBusy || controller.replaced)
                }
            }
            HStack(spacing: 6) {
                Pill(text: row.source.label, color: row.source.color)
                Pill(text: row.qualityLabel, color: row.preview == nil ? .secondary : .indigo)
                    .help(row.preview == nil ? "平台公布的音轨信息，试听时会核实文件的实际编码和码率" : "来自已下载文件的音频参数")
                if row.inspection == .checking && row.status == .candidate {
                    ProgressView().controlSize(.mini).accessibilityLabel("正在探测音轨")
                } else if case .unavailable = row.inspection, row.supportsInspection, row.status == .candidate {
                    Button("重试探测") { controller.retryInspection(row) }
                        .controlSize(.mini).disabled(controller.isReplacing || controller.replaced)
                }
                if row.duration > 0 { Pill(text: TimeText.format(row.duration)) }
                if row.fileSizeBytes > 0 { Pill(text: ByteCountFormatter.string(fromByteCount: row.fileSizeBytes, countStyle: .file)) }
                if row.hasSignificantDurationDifference {
                    Pill(text: String(format: "时长差 %+.0f 秒", row.durationDeltaSeconds), color: .orange)
                }
                if case .failed = row.status { Text("获取失败，可重试").font(.caption2).foregroundStyle(.red) }
            }.padding(.leading, 34)
        }.padding(.vertical, 10).padding(.horizontal, 8)
            .background(controller.selectedID == row.id ? Color.indigo.opacity(0.07) : .clear, in: RoundedRectangle(cornerRadius: 8))
            .opacity(skipped ? 0.45 : 1)
    }
    var auditionBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let candidate = controller.selected, !controller.replaced {
                if let comparison = controller.comparison {
                    HStack(spacing: 8) {
                        Pill(text: comparison.label, color: comparison.verdict == .lowerBitrate ? .orange : comparison.verdict == .equivalent ? .indigo : .green)
                        Text(comparison.detail).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                Text("原版 \(controller.original.qualitySummary)  →  候选 \(candidate.qualityLabel)")
                    .font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1)
                AuditionControls(audition: controller.audition, engine: controller.audition.engine).disabled(controller.isReplacing)
            }
            HStack {
                Button(controller.replaced ? "关闭" : "取消", role: .cancel) { controller.close(); dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if !controller.replaced {
                    Button("寻找其他版本") { controller.search(nextBatch: true) }.disabled(controller.isBusy)
                    Button("确认替换") { controller.replace() }.buttonStyle(.borderedProminent)
                        .disabled(controller.selected?.preview == nil || controller.isBusy)
                } else { Label("已替换，旧版可从废纸篓恢复", systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(.green) }
            }.controlSize(.regular)
        }
    }
}

private extension AudioCandidateSource {
    var color: Color {
        switch self { case .youtube: return .red; case .archiveOrg: return .green; case .soundcloud: return .orange; case .bilibili: return .indigo; case .directURL: return .blue; case .localFile: return .secondary }
    }
}

private struct AuditionControls: View {
    @ObservedObject var audition: AuditionPlayer
    @ObservedObject var engine: AudioPlayerEngine
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let error = engine.error { Label(error, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(.red).lineLimit(2) }
            HStack(spacing: 10) {
                Picker("A/B 试听", selection: Binding(get: { audition.side }, set: { audition.select($0) })) {
                    ForEach(AuditionSide.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).labelsHidden().frame(width: 208)
                IconButton(symbol: engine.isPlaying ? "pause.fill" : "play.fill", help: engine.isPlaying ? "暂停试听" : "播放试听") { engine.toggle() }
                Text(TimeText.format(engine.currentTime)).font(.system(size: 10, design: .monospaced)).frame(width: 35)
                Slider(value: Binding(get: { engine.currentTime }, set: { engine.seek(to: $0) }), in: 0...max(1, engine.duration)).accessibilityLabel("试听进度")
                Text(TimeText.format(engine.duration)).font(.system(size: 10, design: .monospaced)).frame(width: 35)
            }
        }
    }
}
