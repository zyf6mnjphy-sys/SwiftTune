import Foundation
import AVFoundation
import AppKit
import MediaPlayer
import Combine

public enum PlaybackMode: String, Codable, CaseIterable, Sendable {
    case sequential, shuffle, repeatOne, repeatAll
    public var label: String {
        switch self { case .sequential: return "顺序播放"; case .shuffle: return "随机播放"; case .repeatOne: return "单曲循环"; case .repeatAll: return "列表循环" }
    }
}

public struct PlaybackQueue: Equatable, Sendable {
    public private(set) var tracks: [Track] = []
    public private(set) var currentIndex: Int?
    public var mode: PlaybackMode = .sequential
    private var shuffleBag: [Int] = []
    private var history: [Int] = []
    public init() {}
    public var current: Track? { currentIndex.flatMap { tracks.indices.contains($0) ? tracks[$0] : nil } }
    public mutating func replace(_ tracks: [Track], index: Int = 0) {
        self.tracks = tracks; currentIndex = tracks.isEmpty ? nil : max(0, min(index, tracks.count - 1)); resetShuffle()
    }
    public mutating func select(_ index: Int) { guard tracks.indices.contains(index) else { return }; currentIndex = index; resetShuffle() }
    @discardableResult public mutating func next(automatic: Bool = false) -> Bool {
        guard let index = currentIndex, !tracks.isEmpty else { return false }
        if mode == .repeatOne && automatic { return true }
        if mode == .shuffle {
            if tracks.count == 1 { return true }
            if shuffleBag.isEmpty { shuffleBag = tracks.indices.filter { $0 != index }.shuffled() }
            history.append(index); currentIndex = shuffleBag.removeFirst(); return true
        }
        if index + 1 < tracks.count { currentIndex = index + 1; return true }
        if mode == .repeatAll || mode == .repeatOne { currentIndex = 0; return true }
        return false
    }
    @discardableResult public mutating func previous() -> Bool {
        guard let index = currentIndex else { return false }
        if mode == .shuffle, let last = history.popLast() { currentIndex = last; return true }
        if index > 0 { currentIndex = index - 1; return true }
        if mode == .repeatAll, !tracks.isEmpty { currentIndex = tracks.count - 1; return true }
        return false
    }
    public mutating func append(_ track: Track) {
        tracks.append(track); if currentIndex == nil { currentIndex = 0 }; shuffleBag.removeAll()
    }
    public mutating func playNext(_ track: Track) {
        tracks.insert(track, at: currentIndex.map { $0 + 1 } ?? 0)
        if currentIndex == nil { currentIndex = 0 }; resetShuffle()
    }
    public mutating func remove(at index: Int) {
        guard tracks.indices.contains(index) else { return }
        tracks.remove(at: index)
        if tracks.isEmpty { currentIndex = nil }
        else if let currentIndex {
            if index < currentIndex { self.currentIndex = currentIndex - 1 }
            else if currentIndex >= tracks.count { self.currentIndex = tracks.count - 1 }
        }
        resetShuffle()
    }
    public mutating func move(from source: Int, to destination: Int) {
        guard tracks.indices.contains(source), (0...tracks.count).contains(destination) else { return }
        let current = currentIndex
        let item = tracks.remove(at: source), target = max(0, min(destination > source ? destination - 1 : destination, tracks.count))
        tracks.insert(item, at: target)
        if let current {
            if current == source { currentIndex = target }
            else {
                var shifted = current - (source < current ? 1 : 0)
                if target <= shifted { shifted += 1 }; currentIndex = shifted
            }
        }
        resetShuffle()
    }
    public mutating func clearUpcoming() {
        if let current { tracks = [current]; currentIndex = 0 } else { tracks = []; currentIndex = nil }; resetShuffle()
    }
    public mutating func refreshTrack(_ track: Track) {
        for index in tracks.indices where tracks[index].id == track.id { tracks[index] = track }
    }
    public mutating func replaceReferences(_ replacements: [UUID: Track]) {
        for index in tracks.indices { if let replacement = replacements[tracks[index].id] { tracks[index] = replacement } }
    }
    private mutating func resetShuffle() { shuffleBag.removeAll(); history.removeAll() }
}

@MainActor public final class AudioPlayerEngine: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published public private(set) var state = PlaybackQueue()
    @Published public private(set) var isPlaying = false
    @Published public private(set) var currentTime: Double = 0
    @Published public private(set) var duration: Double = 0
    @Published public private(set) var error: String?
    @Published public private(set) var auditionActive = false
    @Published public private(set) var isPreparing = false
    @Published public var volume: Float = 0.8 { didSet { player?.volume = muted ? 0 : max(0, min(1, volume)) } }
    @Published public var muted = false { didSet { player?.volume = muted ? 0 : volume } }
    @Published public var rate: Float = 1 { didSet { player?.rate = rate; publishNowPlaying() } }
    private var player: AVAudioPlayer?
    private var preparationTask: Task<Void, Never>?
    private var preparationID = UUID()
    private var preparedFile: URL?
    private var wantsPlayback = false
    private var timer: Timer?
    private let audioEnabled: Bool
    private let mediaCommandsEnabled: Bool
    private var remoteTargets: [(MPRemoteCommand, Any)] = []
    public var queue: [Track] { state.tracks }
    public var currentIndex: Int? { state.currentIndex }
    public var currentTrack: Track? { state.current }
    public var mode: PlaybackMode { state.mode }
    public init(audioEnabled: Bool = true, mediaCommandsEnabled: Bool = true) {
        self.audioEnabled = audioEnabled; self.mediaCommandsEnabled = mediaCommandsEnabled
        super.init()
        if mediaCommandsEnabled { configureRemoteCommands() }
        if audioEnabled {
            timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, let player = self.player, self.isPlaying else { return }
                    self.currentTime = player.currentTime
                }
            }
            if let timer { RunLoop.main.add(timer, forMode: .common) }
        }
    }
    deinit {
        timer?.invalidate(); preparationTask?.cancel()
        if let preparedFile { try? FileManager.default.removeItem(at: preparedFile) }
        for (command, target) in remoteTargets { command.removeTarget(target) }
    }
    public func play(_ tracks: [Track], index: Int = 0, shuffle: Bool = false) {
        state.replace(tracks, index: index)
        if shuffle { state.mode = .shuffle }
        loadCurrent(autoplay: true)
    }
    public func selectQueueIndex(_ index: Int) { state.select(index); loadCurrent(autoplay: true) }
    public func prepare(_ track: Track) { state.replace([track]); loadCurrent(autoplay: false) }
    public func toggle() { isPlaying ? pause() : resume() }
    public func pause() { wantsPlayback = false; player?.pause(); isPlaying = false; publishNowPlaying() }
    public func beginAudition() { pause(); auditionActive = true }
    public func endAudition() { auditionActive = false }
    public func resume() {
        guard currentTrack != nil, !auditionActive else { return }
        wantsPlayback = true
        if isPreparing, player == nil { return }
        if currentTime >= duration && duration > 0 { seek(to: 0) }
        if audioEnabled {
            guard let player else { loadCurrent(autoplay: true); return }
            isPlaying = player.play()
        } else { isPlaying = true }
        publishNowPlaying()
    }
    public func seek(to time: Double) {
        guard time.isFinite else { return }
        currentTime = max(0, min(duration, time)); player?.currentTime = currentTime; publishNowPlaying()
    }
    public func next(automatic: Bool = false) {
        if state.next(automatic: automatic) { loadCurrent(autoplay: true) }
        else { pause(); currentTime = duration }
    }
    public func previous() {
        if currentTime > 3 { seek(to: 0) }
        else if state.previous() { loadCurrent(autoplay: true) }
        else { seek(to: 0) }
    }
    public func setMode(_ mode: PlaybackMode) { state.mode = mode }
    public func appendToQueue(_ track: Track) { state.append(track) }
    public func playNext(_ track: Track) { state.playNext(track) }
    public func removeFromQueue(at index: Int) {
        let removingCurrent = index == currentIndex, playing = isPlaying
        state.remove(at: index)
        if removingCurrent { loadCurrent(autoplay: playing) }
    }
    public func reorder(from: Int, to: Int) { state.move(from: from, to: to) }
    public func clearUpcoming() { state.clearUpcoming() }
    public func clearQueue() { state.replace([]); loadCurrent(autoplay: false) }
    public func refreshTrack(_ track: Track) { state.refreshTrack(track); publishNowPlaying() }
    public func replaceReferences(_ replacements: [UUID: Track]) { state.replaceReferences(replacements); publishNowPlaying() }
    public func replaceAudio(_ track: Track) {
        let current = currentTrack?.id == track.id, time = currentTime, playing = isPlaying
        state.refreshTrack(track)
        if current { loadCurrent(autoplay: false); seek(to: time); if playing { resume() } }
        else { publishNowPlaying() }
    }
    private func loadCurrent(autoplay: Bool) {
        let autoplay = autoplay && !auditionActive
        preparationTask?.cancel(); preparationTask = nil; preparationID = UUID(); isPreparing = false; wantsPlayback = autoplay
        player?.stop(); player = nil; currentTime = 0; error = nil; isPlaying = false
        if let preparedFile { try? FileManager.default.removeItem(at: preparedFile); self.preparedFile = nil }
        guard let track = currentTrack else { duration = 0; publishNowPlaying(); return }
        duration = track.metadata.duration
        guard audioEnabled else { isPlaying = autoplay; return }
        do { try openAudio(track.url, autoplay: autoplay) }
        catch {
            guard ["opus", "ogg"].contains(track.url.pathExtension.lowercased()) else {
                self.error = "无法播放 \(track.metadata.title)：\(error.localizedDescription)"; publishNowPlaying(); return
            }
            isPreparing = true; let token = preparationID
            preparationTask = Task {
                defer { if preparationID == token { isPreparing = false; preparationTask = nil } }
                do {
                    let url = try await NativeAudioPreparation.decode(track.url)
                    guard !Task.isCancelled, preparationID == token else { try? FileManager.default.removeItem(at: url); return }
                    preparedFile = url
                    let position = currentTime
                    try openAudio(url, autoplay: false); seek(to: position)
                    if wantsPlayback && !auditionActive { resume() }
                } catch is CancellationError {} catch { self.error = "无法解码 \(track.metadata.title)：\(error.localizedDescription)"; publishNowPlaying() }
            }
        }
    }
    public func waitForPreparation() async { await preparationTask?.value }
    public func shutdown() async {
        let pending = preparationTask
        clearQueue(); await pending?.value
    }
    private func openAudio(_ url: URL, autoplay: Bool) throws {
        let audio = try MislabeledAudio.player(for: url)
        audio.delegate = self; audio.enableRate = true; audio.rate = rate; audio.volume = muted ? 0 : volume
        guard audio.duration > 0, audio.prepareToPlay() else { throw SwiftTuneError.message("无法准备音频播放") }
        player = audio; duration = audio.duration
        if autoplay { isPlaying = audio.play(); if !isPlaying { throw SwiftTuneError.message("音频设备无法开始播放") } }
        publishNowPlaying()
    }
    nonisolated public func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            guard let self, self.player === player else { return }
            if flag { self.next(automatic: true) } else { self.error = "音频解码未正常结束"; self.pause() }
        }
    }
    private func publishNowPlaying() {
        guard mediaCommandsEnabled else { return }
        guard let track = currentTrack else { MPNowPlayingInfoCenter.default().nowPlayingInfo = nil; return }
        var info: [String: Any] = [MPMediaItemPropertyTitle: track.metadata.title, MPMediaItemPropertyArtist: track.metadata.artist,
            MPMediaItemPropertyAlbumTitle: track.metadata.album, MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime, MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? rate : 0]
        if let path = track.metadata.artworkPath, let art = NSImage(contentsOfFile: path) {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: art.size) { _ in art }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
    }
    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        func add(_ command: MPRemoteCommand, action: @escaping @MainActor () -> Void) {
            let target = command.addTarget { _ in Task { @MainActor in action() }; return .success }
            remoteTargets.append((command, target))
        }
        add(center.playCommand) { [weak self] in self?.resume() }
        add(center.pauseCommand) { [weak self] in self?.pause() }
        add(center.togglePlayPauseCommand) { [weak self] in self?.toggle() }
        add(center.nextTrackCommand) { [weak self] in self?.next() }
        add(center.previousTrackCommand) { [weak self] in self?.previous() }
        let target = center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let position = event.positionTime
            Task { @MainActor [weak self] in self?.seek(to: position) }; return .success
        }
        remoteTargets.append((center.changePlaybackPositionCommand, target))
    }
}
