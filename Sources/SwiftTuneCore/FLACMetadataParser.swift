import Foundation

public struct FLACMetadata: Equatable, Sendable {
    public var sampleRate = 0
    public var bitDepth = 0
    public var channels = 0
    public var totalSamples: UInt64 = 0
    public var comments: [String: String] = [:]
    public var artwork: Data?
    public var artworkMIME: String?
    public var duration: Double { sampleRate > 0 ? Double(totalSamples) / Double(sampleRate) : 0 }
    public init() {}
}

/// Bounded, byte-wise reads avoid alignment traps and never load audio frames into memory.
public enum FLACMetadataParser {
    public static let maximumMetadataBytes = 64 * 1024 * 1024
    public static func parse(url: URL) throws -> FLACMetadata {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard try file.read(upToCount: 4) == Data("fLaC".utf8) else { throw SwiftTuneError.message("不是 FLAC 文件") }
        var result = FLACMetadata(), consumed = 4
        while true {
            guard let header = try file.read(upToCount: 4), header.count == 4 else { break }
            let bytes = [UInt8](header)
            let length = Int(bytes[1]) << 16 | Int(bytes[2]) << 8 | Int(bytes[3])
            guard length <= maximumMetadataBytes - consumed else { break }
            guard let payload = try file.read(upToCount: length), payload.count == length else { break }
            consume(type: bytes[0] & 0x7f, data: payload, into: &result)
            consumed += length + 4
            if bytes[0] & 0x80 != 0 { break }
        }
        return result
    }
    public static func parse(data: Data) -> FLACMetadata? {
        let bytes = [UInt8](data)
        guard bytes.count >= 4, Array(bytes[0..<4]) == Array("fLaC".utf8) else { return nil }
        var offset = 4, result = FLACMetadata()
        while offset <= bytes.count - 4 && offset < maximumMetadataBytes {
            let type = bytes[offset], length = Int(bytes[offset+1]) << 16 | Int(bytes[offset+2]) << 8 | Int(bytes[offset+3])
            offset += 4
            guard length <= bytes.count - offset, length <= maximumMetadataBytes - offset else { break }
            consume(type: type & 0x7f, data: Data(bytes[offset..<(offset + length)]), into: &result)
            offset += length
            if type & 0x80 != 0 { break }
        }
        return result
    }
    private static func consume(type: UInt8, data: Data, into result: inout FLACMetadata) {
        var reader = ByteReader(data)
        switch type {
        case 0:
            guard data.count == 34 else { return }
            reader.offset = 10
            guard let packed = reader.uint64BE() else { return }
            result.sampleRate = Int(packed >> 44)
            result.channels = Int((packed >> 41) & 7) + 1
            result.bitDepth = Int((packed >> 36) & 31) + 1
            result.totalSamples = packed & 0x0000_000f_ffff_ffff
        case 4:
            guard let vendorLength = reader.uint32LE(), reader.read(Int(vendorLength)) != nil,
                  let count = reader.uint32LE(), count <= 100_000 else { return }
            for _ in 0..<count {
                guard let length = reader.uint32LE(), let bytes = reader.read(Int(length)),
                      let text = String(data: bytes, encoding: .utf8), let equals = text.firstIndex(of: "=") else { break }
                let key = text[..<equals].uppercased(), value = String(text[text.index(after: equals)...])
                if let previous = result.comments[key], previous != value { result.comments[key] = previous + "; " + value }
                else { result.comments[key] = value }
            }
        case 6:
            guard let pictureType = reader.uint32BE(), let mimeLength = reader.uint32BE(),
                  let mime = reader.read(Int(mimeLength)), let descriptionLength = reader.uint32BE(),
                  reader.read(Int(descriptionLength)) != nil, reader.read(16) != nil,
                  let size = reader.uint32BE(), let picture = reader.read(Int(size)), !picture.isEmpty else { return }
            if result.artwork == nil || pictureType == 3 {
                result.artwork = picture; result.artworkMIME = String(data: mime, encoding: .utf8)
            }
        default: break
        }
    }
}

private struct ByteReader {
    let bytes: [UInt8]
    var offset = 0
    init(_ data: Data) { bytes = [UInt8](data) }
    mutating func read(_ count: Int) -> Data? {
        guard count >= 0, offset <= bytes.count, count <= bytes.count - offset else { return nil }
        defer { offset += count }
        return Data(bytes[offset..<(offset + count)])
    }
    mutating func uint32LE() -> UInt32? {
        guard let d = read(4) else { return nil }
        return d.enumerated().reduce(0) { $0 | UInt32($1.element) << ($1.offset * 8) }
    }
    mutating func uint32BE() -> UInt32? {
        guard let d = read(4) else { return nil }
        return d.reduce(0) { $0 << 8 | UInt32($1) }
    }
    mutating func uint64BE() -> UInt64? {
        guard let d = read(8) else { return nil }
        return d.reduce(0) { $0 << 8 | UInt64($1) }
    }
}
