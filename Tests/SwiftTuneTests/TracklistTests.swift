import XCTest
@testable import SwiftTuneCore

final class TracklistTests: XCTestCase {
    func testChaptersInferEndsAndVideoDuration() {
        let video = VideoInfo(title: "1992有哪些好歌", duration: 420, chapters: [.init(title: "周杰伦 - 晴天", start: 0), .init(title: "邓紫棋 - 光年之外", start: 200)])
        let rows = TracklistParser.parse(video: video)
        XCTAssertEqual(rows.count, 2); XCTAssertEqual(rows[0].title, "晴天"); XCTAssertEqual(rows[0].artist, "周杰伦")
        XCTAssertEqual(rows[0].endSeconds, 200); XCTAssertEqual(rows[1].endSeconds, 420); XCTAssertEqual(rows[0].year, 1992)
    }
    func testMultiPageUsesOwnTimelineAndSource() {
        let video = VideoInfo(title: "合集", pages: [.init(title: "周杰伦 - 晴天", duration: 270, index: 1), .init(title: "后来 - 刘若英", duration: 300, index: 2)], sourceURL: URL(string: "https://www.bilibili.com/video/BV1234567890"))
        let rows = TracklistParser.parse(video: video)
        XCTAssertEqual(rows.count, 2); XCTAssertEqual(rows[1].startSeconds, 0); XCTAssertEqual(rows[1].endSeconds, 300)
        XCTAssertEqual(rows[1].artist, "刘若英"); XCTAssertTrue(rows[1].sourceURL?.absoluteString.hasSuffix("?p=2") == true)
    }
    func testDescriptionMMSSAndHours() {
        let rows = TracklistParser.parse(video: .init(title: "经典", duration: 4000, description: "00:00 周杰伦 - 晴天\n01:23 邓紫棋 - 光年之外\n1:02:15 后来 - 刘若英"))
        XCTAssertEqual(rows.map(\.startSeconds), [0, 83, 3735]); XCTAssertEqual(rows.map(\.endSeconds), [83, 3735, 4000])
    }
    func testExplicitHyphenAndTildeRanges() {
        let rows = TracklistParser.parse(text: "00:15-04:20 周杰伦 - 晴天\n03:12 ~ 07:05 邓紫棋 - 光年之外")
        XCTAssertEqual(rows[0].startSeconds, 15); XCTAssertEqual(rows[0].endSeconds, 260)
        XCTAssertEqual(rows[1].startSeconds, 192); XCTAssertEqual(rows[1].endSeconds, 425)
        XCTAssertEqual(rows[0].title, "晴天")
    }
    func testBracketedAndTrailingTimestamps() {
        let rows = TracklistParser.parse(text: "[03:12] 周杰伦 - 晴天\n邓紫棋 - 光年之外 [07:05]")
        XCTAssertEqual(rows.count, 2); XCTAssertEqual(rows[0].title, "晴天"); XCTAssertEqual(rows[1].title, "光年之外")
    }
    func testNumberedUntimedLists() {
        let rows = TracklistParser.parse(text: "1. 周杰伦 - 晴天\n02、《光年之外》邓紫棋\n3）后来 - 刘若英\n• 朴树 - New Boy")
        XCTAssertEqual(rows.count, 4); XCTAssertEqual(rows.map(\.title), ["晴天", "光年之外", "后来", "New Boy"])
        XCTAssertEqual(rows.map(\.artist), ["周杰伦", "邓紫棋", "刘若英", "朴树"]); XCTAssertTrue(rows.allSatisfy { $0.startSeconds == nil })
    }
    func testYearEraAndGenre() {
        let context = TracklistParser.inferContext(title: "1992有哪些好歌", tags: ["华语", "怀旧"])
        XCTAssertEqual(context.year, 1992); XCTAssertEqual(context.era, "1990年代"); XCTAssertEqual(context.genre, "华语 · 怀旧")
        XCTAssertEqual(TracklistParser.inferContext(title: "90年代粤语金曲").era, "1990年代")
        XCTAssertEqual(TracklistParser.inferContext(title: "00年代流行").era, "2000年代")
    }
    func testNoHallucinatedTracksFromDescriptionProse() {
        XCTAssertTrue(TracklistParser.parse(text: "1992有哪些好歌\n请大家点赞关注！\n总时长 12:34").isEmpty)
        XCTAssertTrue(TracklistParser.parse(text: "随便的简介\n未经证实的信息").isEmpty)
    }
    func testLastUntimedEndStaysNilWithoutDuration() {
        let rows = TracklistParser.parse(text: "00:00 周杰伦 - 晴天\n04:20 后来 - 刘若英")
        XCTAssertEqual(rows[0].endSeconds, 260); XCTAssertNil(rows[1].endSeconds)
    }
    func testFractionalTimestampsAndDuplicateStarts() {
        let rows = TracklistParser.parse(text: "[00:12.50] 甲 - 歌一\n[00:12.50] 乙 - 歌二\n01:20 丙 - 歌三")
        XCTAssertEqual(rows[0].startSeconds, 12.5); XCTAssertEqual(rows[0].endSeconds, 80); XCTAssertEqual(rows[1].endSeconds, 80)
    }
    func testInvalidRangesCannotSlice() {
        XCTAssertFalse(ImportTrack(title: "a", startSeconds: 20, endSeconds: 10).canSlice)
        XCTAssertFalse(ImportTrack(title: "a", startSeconds: -.infinity, endSeconds: 10).canSlice)
    }
    func testAcquisitionRequiresSourceAndExplicitUntimedConfirmation() {
        let video = VideoInfo(title: "合集", sourceURL: URL(string: "https://www.bilibili.com/video/BV1234567890"))
        let timed = ImportTrack(title: "歌曲", startSeconds: 0, endSeconds: 10)
        XCTAssertFalse(timed.canAcquire(from: .init(title: "纯文本")))
        XCTAssertTrue(timed.canAcquire(from: video))
        var untimed = ImportTrack(title: "歌曲", sourceURL: video.sourceURL)
        XCTAssertFalse(untimed.canAcquire(from: video))
        untimed.sourceConfirmed = true; XCTAssertTrue(untimed.canAcquire(from: video))
        untimed.startSeconds = 10; XCTAssertFalse(untimed.canAcquire(from: video))
    }
    func testWebAPISelectedPageIsNotWholeCompilation() throws {
        let json = Data(#"{"code":0,"data":{"title":"合集","duration":500,"owner":{"name":"UP"},"pages":[{"page":1,"part":"歌一","duration":200},{"page":2,"part":"歌二","duration":300}]}}"#.utf8)
        let info = try BilibiliService.decodeWebAPI(json, sourceURL: URL(string: "https://www.bilibili.com/video/BV1234567890?p=2")!)
        XCTAssertEqual(info.title, "歌二"); XCTAssertEqual(info.duration, 300); XCTAssertTrue(info.pages.isEmpty)
    }
    func testYTDLPChaptersDecode() throws {
        let data = Data(#"{"title":"视频","uploader":"UP","duration":100,"chapters":[{"title":"甲 - 歌","start_time":0,"end_time":100}],"tags":["流行"]}"#.utf8)
        let info = try BilibiliService.decodeYTDLP(data)
        XCTAssertEqual(info.chapters.count, 1); XCTAssertEqual(info.tags, ["流行"]); XCTAssertEqual(info.duration, 100)
    }
    func testAIKeepsDeterministicTimestampsAndMissingSongs() throws {
        let rows = [ImportTrack(title: "晴天", artist: "周杰伦", startSeconds: 0, endSeconds: 100), ImportTrack(title: "后来", artist: "刘若英", startSeconds: 100, endSeconds: 200)]
        let json = Data(#"{"tracks":[{"title":"晴天","artist":"周杰伦","startSeconds":999,"endSeconds":1000}]}"#.utf8)
        let result = try AITracklistClient.decodeAndMerge(json, deterministic: rows, video: .init(title: "歌单", duration: 200))
        XCTAssertEqual(result.count, 2); XCTAssertEqual(result[0].startSeconds, 0); XCTAssertEqual(result[0].endSeconds, 100)
        XCTAssertEqual(result[1].title, "后来")
    }
    func testAIRejectsEmptyAndInvalidPayload() {
        XCTAssertThrowsError(try AITracklistClient.decodeAndMerge(Data("{}".utf8), deterministic: [], video: .init(title: "a")))
        XCTAssertThrowsError(try AITracklistClient.decodeAndMerge(Data(#"{"tracks":[]}"#.utf8), deterministic: [], video: .init(title: "a")))
    }
    func testBilibiliURLValidation() {
        XCTAssertEqual(BilibiliService.bvid(in: "https://www.bilibili.com/video/BV1234567890/"), "BV1234567890")
        XCTAssertTrue(BilibiliService.isPublicBilibiliURL(URL(string: "https://b23.tv/abcd")!))
        XCTAssertEqual(BilibiliService.secureArtworkURL("http://i0.hdslb.com/cover.jpg")?.scheme, "https")
        XCTAssertEqual(BilibiliService.secureArtworkURL("//i0.hdslb.com/cover.jpg")?.scheme, "https")
        for url in ["https://bilibili.com.evil.com/video/BV1234567890", "file:///tmp/a", "https://user:pass@bilibili.com/a"] {
            XCTAssertFalse(BilibiliService.isPublicBilibiliURL(URL(string: url)!))
        }
    }
}
