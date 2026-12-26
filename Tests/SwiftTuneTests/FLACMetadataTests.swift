import XCTest
@testable import SwiftTuneCore

enum Fixtures {
    static func be32(_ value: UInt32) -> Data { Data((0..<4).reversed().map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }) }
    static func le32(_ value: UInt32) -> Data { Data((0..<4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }) }
    static func block(_ type: UInt8, _ bytes: Data, last: Bool = false) -> Data {
        Data([type | (last ? 128 : 0), UInt8(truncatingIfNeeded: bytes.count >> 16), UInt8(truncatingIfNeeded: bytes.count >> 8), UInt8(truncatingIfNeeded: bytes.count)]) + bytes
    }
    static func stream(rate: UInt64 = 96000, bits: UInt64 = 24, samples: UInt64 = 96000 * 123) -> Data {
        let packed = rate << 44 | UInt64(1) << 41 | (bits - 1) << 36 | samples
        return Data(repeating: 0, count: 10) + Data((0..<8).reversed().map { UInt8(truncatingIfNeeded: packed >> ($0 * 8)) }) + Data(repeating: 0, count: 16)
    }
    static func comments(_ items: [String]) -> Data {
        items.reduce(le32(4) + Data("test".utf8) + le32(UInt32(items.count))) { result, item in result + le32(UInt32(item.utf8.count)) + Data(item.utf8) }
    }
    static func picture(_ image: Data = Data([137, 80, 78, 71]), type: UInt32 = 3) -> Data {
        let mime = Data("image/png".utf8)
        return be32(type) + be32(UInt32(mime.count)) + mime + be32(0) + be32(600) + be32(600) + be32(24) + be32(0) + be32(UInt32(image.count)) + image
    }
    static var flac: Data {
        Data("fLaC".utf8) + block(0, stream()) + block(4, comments(["TITLE=光年之外", "ARTIST=G.E.M.邓紫棋", "ALBUM=测试专辑", "DATE=2016-12-30", "GENRE=流行", "LYRICS=[00:01.00]测试"])) + block(6, picture(), last: true)
    }
    static func temp() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("SwiftTuneTests-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true); return url
    }
    static func track(_ title: String, artist: String = "周杰伦", ext: String = "flac", duration: Double = 100) -> Track {
        var metadata = AudioMetadata(title: title, artist: artist); metadata.duration = duration
        return Track(url: URL(fileURLWithPath: "/synthetic/\(artist)-\(title).\(ext)"), metadata: metadata)
    }
}

final class FLACMetadataTests: XCTestCase {
    func testStreamInfoAccuratelyUnpacks64Bits() throws {
        let parsed = try XCTUnwrap(FLACMetadataParser.parse(data: Fixtures.flac))
        XCTAssertEqual(parsed.sampleRate, 96000); XCTAssertEqual(parsed.bitDepth, 24)
        XCTAssertEqual(parsed.channels, 2); XCTAssertEqual(parsed.totalSamples, 11_808_000)
        XCTAssertEqual(parsed.duration, 123, accuracy: 0.0001)
    }
    func testUTF8VorbisTagsAndEmbeddedLyrics() throws {
        let parsed = try XCTUnwrap(FLACMetadataParser.parse(data: Fixtures.flac))
        XCTAssertEqual(parsed.comments["TITLE"], "光年之外"); XCTAssertEqual(parsed.comments["ARTIST"], "G.E.M.邓紫棋")
        XCTAssertEqual(parsed.comments["LYRICS"], "[00:01.00]测试"); XCTAssertEqual(parsed.comments["DATE"], "2016-12-30")
    }
    func testEmbeddedPicture() throws {
        let parsed = try XCTUnwrap(FLACMetadataParser.parse(data: Fixtures.flac))
        XCTAssertEqual(parsed.artwork, Data([137, 80, 78, 71])); XCTAssertEqual(parsed.artworkMIME, "image/png")
    }
    func testFrontCoverPreferredOverBack() {
        let data = Data("fLaC".utf8) + Fixtures.block(6, Fixtures.picture(Data([1]), type: 4)) + Fixtures.block(6, Fixtures.picture(Data([2]), type: 3), last: true)
        XCTAssertEqual(FLACMetadataParser.parse(data: data)?.artwork, Data([2]))
    }
    func testFileHandleParserMatchesDataParser() throws {
        let dir = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("fixture.flac"); try Fixtures.flac.write(to: url)
        XCTAssertEqual(try FLACMetadataParser.parse(url: url), FLACMetadataParser.parse(data: Fixtures.flac))
    }
    func testTruncatedAndMaliciousLengthsNeverCrash() {
        for length in 0..<Fixtures.flac.count { _ = FLACMetadataParser.parse(data: Fixtures.flac.prefix(length)) }
        let malicious = Data("fLaC".utf8) + Fixtures.block(4, Fixtures.le32(UInt32.max) + Data([0]), last: true)
        XCTAssertEqual(FLACMetadataParser.parse(data: malicious)?.comments, [:])
        XCTAssertNil(FLACMetadataParser.parse(data: Data([0, 0, 0, 0])))
    }
    func testDeterministicMalformedFuzz() {
        var state: UInt64 = 42
        for count in 0..<512 {
            var bytes = Data("fLaC".utf8)
            for _ in 0..<count { state = state &* 6364136223846793005 &+ 1; bytes.append(UInt8(truncatingIfNeeded: state >> 32)) }
            _ = FLACMetadataParser.parse(data: bytes)
        }
    }
    func testDuplicateCaseInsensitiveComments() {
        let data = Data("fLaC".utf8) + Fixtures.block(4, Fixtures.comments(["artist=甲", "ARTIST=乙", "TITLE=a=b"]), last: true)
        XCTAssertEqual(FLACMetadataParser.parse(data: data)?.comments["ARTIST"], "甲; 乙")
        XCTAssertEqual(FLACMetadataParser.parse(data: data)?.comments["TITLE"], "a=b")
    }
    func testInvalidSignatureThrowsForFiles() throws {
        let dir = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("bad.flac"); try Data([1, 2, 3]).write(to: file)
        XCTAssertThrowsError(try FLACMetadataParser.parse(url: file))
    }
    func testZeroSampleRateSafeDuration() {
        let data = Data("fLaC".utf8) + Fixtures.block(0, Fixtures.stream(rate: 0), last: true)
        XCTAssertEqual(FLACMetadataParser.parse(data: data)?.duration, 0)
    }
}
