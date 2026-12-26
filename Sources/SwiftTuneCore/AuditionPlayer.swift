import Foundation
import Combine

public enum AuditionSide: String, CaseIterable, Sendable { case original = "试听原版", candidate = "试听候选" }

/// An isolated native decoder with no Now Playing / media-key registration.
@MainActor public final class AuditionPlayer: ObservableObject {
    public let engine: AudioPlayerEngine
    public let original: Track
    @Published public private(set) var candidate: Track?
    @Published public private(set) var side: AuditionSide = .original
    public init(original: Track, audioEnabled: Bool = true) {
        self.original = original; engine = AudioPlayerEngine(audioEnabled: audioEnabled, mediaCommandsEnabled: false)
        engine.prepare(original)
    }
    public func setCandidate(_ track: Track) { engine.pause(); candidate = track }
    public func select(_ side: AuditionSide, autoplay: Bool? = nil) {
        guard let track = side == .original ? original : candidate else { return }
        let time = engine.currentTime, playing = autoplay ?? engine.isPlaying
        engine.pause(); self.side = side; engine.prepare(track); engine.seek(to: time)
        if playing { engine.resume() }
    }
    public func stop() { engine.pause(); engine.clearQueue() }
}
