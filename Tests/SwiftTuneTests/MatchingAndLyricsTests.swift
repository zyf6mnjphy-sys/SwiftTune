import XCTest
@testable import SwiftTuneCore

final class MatchingTests: XCTestCase {
    func testTraditionalSimplifiedMatch() {
        let track = Fixtures.track("發如雪", artist: "周杰倫")
        XCTAssertEqual(TrackMatcher.bestMatch(for: .init(title: "发如雪", artist: "周杰伦"), in: [track])?.track.id, track.id)
    }
    func testArtistAliasAndFilenameParsing() {
        let pair = FilenameParser.parse("G.E.M.邓紫棋-光年之外.flac")
        XCTAssertEqual(pair.title, "光年之外"); XCTAssertEqual(pair.artist, "G.E.M.邓紫棋")
        let local = Fixtures.track(pair.title, artist: pair.artist)
        XCTAssertNotNil(TrackMatcher.bestMatch(for: .init(title: "光年之外", artist: "邓紫棋"), in: [local]))
    }
    func testBracketsAndSuffixes() {
        XCTAssertEqual(TrackMatcher.normalize("晴天 (Live)（纯享版）[Official]【高音质】"), "晴天")
        XCTAssertEqual(TrackMatcher.normalize("New Boy Remastered"), "newboy")
    }
    func testLosslessWinsEvenWhenLossyComesFirst() {
        let mp3 = Fixtures.track("晴天", ext: "mp3"), flac = Fixtures.track("晴天")
        XCTAssertEqual(TrackMatcher.bestMatch(for: .init(title: "晴天", artist: "周杰伦"), in: [mp3, flac])?.track.id, flac.id)
    }
    func testWrongKnownArtistDoesNotMatch() {
        XCTAssertNil(TrackMatcher.bestMatch(for: .init(title: "晴天", artist: "刘若英"), in: [Fixtures.track("晴天", artist: "周杰伦")]))
    }
    func testMissingArtistStillMatchesTitle() {
        XCTAssertNotNil(TrackMatcher.bestMatch(for: .init(title: "晴天"), in: [Fixtures.track("晴天")]))
        XCTAssertNil(TrackMatcher.bestMatch(for: .init(title: ""), in: [Fixtures.track("晴天")]))
    }
    func testFilenameChineseParenthesesRemainInDisplay() {
        let pair = FilenameParser.parse("七叔（叶泽浩）-踏山河.flac")
        XCTAssertEqual(pair.artist, "七叔（叶泽浩）"); XCTAssertEqual(pair.title, "踏山河")
        let snow = FilenameParser.parse("周杰伦-发如雪(Snowy hair).flac")
        XCTAssertEqual(snow.title, "发如雪(Snowy hair)")
    }
    func testFilenameTitleOnly() { XCTAssertEqual(FilenameParser.parse("New Boy.m4a").title, "New Boy"); XCTAssertEqual(FilenameParser.parse("New Boy.m4a").artist, "") }
    func testEnglishFuzzyTypoAndNoFalseChineseShortMatch() {
        XCTAssertNotNil(TrackMatcher.bestMatch(for: .init(title: "Bohemian Rapsody", artist: "Queen"), in: [Fixtures.track("Bohemian Rhapsody", artist: "Queen")]))
        XCTAssertNil(TrackMatcher.bestMatch(for: .init(title: "晴天"), in: [Fixtures.track("雨天")]))
    }
    func testSubstringArtistAndPunctuation() {
        XCTAssertNotNil(TrackMatcher.bestMatch(for: .init(title: "A Song!", artist: "陈奕迅"), in: [Fixtures.track("A Song", artist: "陈奕迅 / 王菲")]))
        XCTAssertEqual(TrackMatcher.normalizeArtist("G.E.M."), "邓紫棋")
    }
}

final class LyricsTests: XCTestCase {
    func testMultipleTimestampsProduceDistinctLines() {
        let lines = LRCParser.parse("[00:12.00][01:45.00]副歌")
        XCTAssertEqual(lines.map(\.time), [12, 105]); XCTAssertEqual(lines.map(\.text), ["副歌", "副歌"])
    }
    func testChronologicalSortAndActiveLookup() {
        let lines = LRCParser.parse("[01:00.00]后\n[00:02.50]前\n[00:12.30]中")
        XCTAssertEqual(lines.map(\.text), ["前", "中", "后"])
        XCTAssertNil(LRCParser.activeIndex(at: 2, in: lines)); XCTAssertEqual(LRCParser.activeIndex(at: 12.3, in: lines), 1)
        XCTAssertEqual(LRCParser.activeIndex(at: 999, in: lines), 2)
    }
    func testEnhancedWordTimestampsStripped() {
        let lines = LRCParser.parse("[00:10.123]<00:10.123>你<00:11.00>好")
        XCTAssertEqual(lines.first?.time ?? 0, 10.123, accuracy: 0.0001); XCTAssertEqual(lines.first?.text, "你好")
    }
    func testFractionPrecision() {
        let lines = LRCParser.parse("[00:01.5]a\n[00:02.05]b\n[00:03:125]c")
        XCTAssertEqual(lines.map(\.time), [1.5, 2.05, 3.125])
    }
    func testOffsetAndMetadata() {
        let lines = LRCParser.parse("[ar:歌手]\n[offset:-500]\n[00:02.00]歌词")
        XCTAssertEqual(lines.count, 1); XCTAssertEqual(lines[0].time, 1.5)
    }
    func testEmptyAndMalformedLyrics() {
        XCTAssertTrue(LRCParser.parse("普通歌词\n[bad]\n[00:99.00]bad").isEmpty)
        XCTAssertNil(LRCParser.activeIndex(at: 0, in: []))
        XCTAssertNil(LRCParser.activeIndex(at: .nan, in: LRCParser.parse("[00:01]x")))
    }
    func testDuplicateTimestampsStable() {
        let lines = LRCParser.parse("[00:01]原文\n[00:01]翻译")
        XCTAssertEqual(lines.map(\.text), ["原文", "翻译"]); XCTAssertEqual(LRCParser.activeIndex(at: 1, in: lines), 1)
    }
}
