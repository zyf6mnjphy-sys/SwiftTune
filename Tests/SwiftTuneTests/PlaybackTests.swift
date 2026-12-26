import XCTest
@testable import SwiftTuneCore

final class PlaybackTests: XCTestCase {
    let songs = [Fixtures.track("一"), Fixtures.track("二"), Fixtures.track("三"), Fixtures.track("四")]
    func testSequentialStopsAtEnd() {
        var queue = PlaybackQueue(); queue.replace(songs, index: 3)
        XCTAssertFalse(queue.next(automatic: true)); XCTAssertEqual(queue.currentIndex, 3)
    }
    func testRepeatAllWrapsBothDirections() {
        var queue = PlaybackQueue(); queue.replace(songs, index: 3); queue.mode = .repeatAll
        XCTAssertTrue(queue.next()); XCTAssertEqual(queue.currentIndex, 0)
        XCTAssertTrue(queue.previous()); XCTAssertEqual(queue.currentIndex, 3)
    }
    func testRepeatOneAutomaticKeepsTrackManualAdvances() {
        var queue = PlaybackQueue(); queue.replace(songs); queue.mode = .repeatOne
        XCTAssertTrue(queue.next(automatic: true)); XCTAssertEqual(queue.currentIndex, 0)
        XCTAssertTrue(queue.next()); XCTAssertEqual(queue.currentIndex, 1)
    }
    func testShuffleVisitsAllSongsBeforeRepeating() {
        var queue = PlaybackQueue(); queue.replace(songs); queue.mode = .shuffle
        var visited: Set<Int> = [0]
        for _ in 0..<3 { XCTAssertTrue(queue.next()); visited.insert(queue.currentIndex!) }
        XCTAssertEqual(visited.count, 4)
        let previous = queue.currentIndex; XCTAssertTrue(queue.next()); XCTAssertNotEqual(previous, queue.currentIndex)
    }
    func testShufflePreviousReturnsHistory() {
        var queue = PlaybackQueue(); queue.replace(songs); queue.mode = .shuffle
        _ = queue.next(); let index = queue.currentIndex; _ = queue.next(); _ = queue.previous()
        XCTAssertEqual(queue.currentIndex, index)
    }
    func testQueueInsertAndAppend() {
        var queue = PlaybackQueue(); queue.replace([songs[0], songs[3]]); queue.playNext(songs[1]); queue.append(songs[2])
        XCTAssertEqual(queue.tracks.map(\.id), [songs[0].id, songs[1].id, songs[3].id, songs[2].id])
    }
    func testRemoveBeforeCurrentPreservesCurrentTrack() {
        var queue = PlaybackQueue(); queue.replace(songs, index: 2); queue.remove(at: 0)
        XCTAssertEqual(queue.current?.id, songs[2].id); XCTAssertEqual(queue.currentIndex, 1)
        queue.remove(at: 1); XCTAssertEqual(queue.current?.id, songs[3].id)
    }
    func testReorderPreservesCurrentIncludingDuplicateTrackIDs() {
        var queue = PlaybackQueue(); queue.replace(songs, index: 1); queue.move(from: 0, to: 4)
        XCTAssertEqual(queue.current?.id, songs[1].id); XCTAssertEqual(queue.currentIndex, 0)
        queue.move(from: 0, to: 3); XCTAssertEqual(queue.current?.id, songs[1].id); XCTAssertEqual(queue.currentIndex, 2)
        queue.replace([songs[0], songs[0], songs[1]], index: 1); queue.move(from: 0, to: 3)
        XCTAssertEqual(queue.currentIndex, 0)
    }
    func testEmptyQueueOperationsStaySafe() {
        var queue = PlaybackQueue(); queue.mode = .shuffle
        XCTAssertFalse(queue.next()); XCTAssertFalse(queue.previous()); queue.remove(at: 99); queue.move(from: 0, to: 1)
        XCTAssertNil(queue.current); queue.append(songs[0]); XCTAssertEqual(queue.currentIndex, 0)
        queue.remove(at: 0); XCTAssertNil(queue.currentIndex)
    }
    func testClearUpcomingKeepsCurrent() {
        var queue = PlaybackQueue(); queue.replace(songs, index: 2); queue.clearUpcoming()
        XCTAssertEqual(queue.tracks, [songs[2]]); XCTAssertEqual(queue.currentIndex, 0)
    }
    func testSyncCopyReferenceMergeKeepsQueuePosition() {
        var copy = songs[0]; copy.id = UUID()
        var queue = PlaybackQueue(); queue.replace([songs[1], copy, songs[2]], index: 1)
        queue.replaceReferences([copy.id: songs[0]])
        XCTAssertEqual(queue.currentIndex, 1); XCTAssertEqual(queue.current?.id, songs[0].id); XCTAssertEqual(queue.tracks.count, 3)
    }
    @MainActor func testEnginePlayPauseSeekClampAndRate() async {
        let engine = AudioPlayerEngine(audioEnabled: false, mediaCommandsEnabled: false)
        engine.play(songs); XCTAssertTrue(engine.isPlaying)
        engine.seek(to: 999); XCTAssertEqual(engine.currentTime, 100)
        engine.seek(to: -10); XCTAssertEqual(engine.currentTime, 0)
        engine.seek(to: .nan); XCTAssertEqual(engine.currentTime, 0)
        engine.rate = 1.25; XCTAssertEqual(engine.rate, 1.25)
        engine.toggle(); XCTAssertFalse(engine.isPlaying); engine.toggle(); XCTAssertTrue(engine.isPlaying)
    }
    @MainActor func testEngineQueueTransitionsAndEnd() async {
        let engine = AudioPlayerEngine(audioEnabled: false, mediaCommandsEnabled: false)
        engine.play(songs, index: 3); engine.next(automatic: true)
        XCTAssertFalse(engine.isPlaying); XCTAssertEqual(engine.currentTime, 100)
        engine.setMode(.repeatAll); engine.next(); XCTAssertEqual(engine.currentIndex, 0); XCTAssertTrue(engine.isPlaying)
        engine.playNext(songs[2]); engine.next(); XCTAssertEqual(engine.currentTrack?.id, songs[2].id)
        engine.removeFromQueue(at: engine.currentIndex!); XCTAssertNotNil(engine.currentTrack)
        engine.clearQueue(); XCTAssertNil(engine.currentTrack); XCTAssertFalse(engine.isPlaying)
    }
    @MainActor func testEnginePreviousRestartsThenMoves() async {
        let engine = AudioPlayerEngine(audioEnabled: false, mediaCommandsEnabled: false)
        engine.play(songs, index: 1); engine.seek(to: 15); engine.previous()
        XCTAssertEqual(engine.currentIndex, 1); XCTAssertEqual(engine.currentTime, 0)
        engine.previous(); XCTAssertEqual(engine.currentIndex, 0)
    }
}
