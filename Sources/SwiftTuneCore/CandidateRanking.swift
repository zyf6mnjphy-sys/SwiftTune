import Foundation

public enum QualitySortOrder: String, CaseIterable, Sendable {
    case quality = "音质优先"
    case match = "匹配度优先"
}

private extension QualityCandidate {
    var availabilityRank: Int {
        switch status {
        case .skipped: return 2
        case .failed: return 1
        default: return 0
        }
    }

    /// Rank the source, not a temporary lossless playback conversion. For
    /// lossless streams, compression ratio is not a measure of fidelity.
    var qualityKey: (Int, Int, Int) {
        let measured = preview?.metadata
        let codec = lossySourceCodec ?? measured?.sourceCodec ?? measured?.codec ?? audioCodec
        let sampleRate = measured?.sampleRate ?? sampleRateHz
        if lossySourceCodec == nil && AudioQuality.isLosslessCodec(codec) {
            return (3, measured?.bitDepth ?? 0, sampleRate)
        }
        let rate: Int
        if let original = measured?.sourceBitrate {
            rate = original / 1000
        } else if AudioQuality.isLosslessCodec(measured?.codec ?? audioCodec) {
            // A lossy original in a lossless wrapper with unknown original bitrate.
            rate = 0
        } else if let measured {
            rate = measured.bitrate / 1000
        } else {
            rate = bitrateKbps
        }
        if rate > 0 { return (2, rate, sampleRate) }
        return codec.isEmpty ? (0, 0, 0) : (1, 0, sampleRate)
    }

    var matchKey: (Double, Double) {
        let delta = duration > 0 && originalDuration > 0 ? abs(durationDeltaSeconds) : .infinity
        return (relevanceScore, -delta)
    }
}

public extension QualityUpgradeService {
    static func ranked(_ candidates: [QualityCandidate], by order: QualitySortOrder = .quality) -> [QualityCandidate] {
        candidates.sorted { a, b in
            if a.availabilityRank != b.availabilityRank { return a.availabilityRank < b.availabilityRank }
            if order == .match, a.matchKey != b.matchKey { return a.matchKey > b.matchKey }
            if a.qualityKey != b.qualityKey { return a.qualityKey > b.qualityKey }
            if a.matchKey != b.matchKey { return a.matchKey > b.matchKey }
            return a.title.localizedStandardCompare(b.title) == .orderedAscending
        }
    }
}
