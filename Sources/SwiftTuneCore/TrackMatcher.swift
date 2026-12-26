import Foundation
import CoreFoundation

public struct TrackMatch: Equatable, Sendable {
    public var track: Track
    public var score: Double
}
public enum TrackMatcher {
    public static func normalize(_ text: String) -> String {
        // Foundation's ICU transform bridges CFStringTransform without unsafe CF casts.
        let simplified = text.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false) ?? text
        let stripped = simplified.lowercased()
            .replacingOccurrences(of: "\\([^)]*\\)|（[^）]*）|\\[[^\\]]*\\]|【[^】]*】", with: "", options: .regularExpression)
            .replacingOccurrences(of: "(?i)\\b(live|remastered|remaster|official|audio|version|hq)\\b|纯享版?|完整版|高音质|无损版?|伴奏版|现场版", with: "", options: .regularExpression)
        return stripped.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined()
    }
    public static func normalizeArtist(_ artist: String) -> String {
        var value = normalize(artist)
        let aliases = ["gem邓紫棋": "邓紫棋", "gem": "邓紫棋", "jaychou": "周杰伦", "jjlin": "林俊杰",
                       "easonchan": "陈奕迅", "fayewong": "王菲", "七叔叶泽浩": "七叔", "叶泽浩": "七叔"]
        for (alias, canonical) in aliases where value == alias { value = canonical; break }
        if value.contains("邓紫棋") { value = "邓紫棋" }
        return value
    }
    public static func similarity(_ first: String, _ second: String) -> Double {
        let a = Array(first), b = Array(second)
        if a == b { return a.isEmpty ? 0 : 1 }
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        // Bound work for pathological metadata; titles never need thousands of characters.
        let left = Array(a.prefix(256)), right = Array(b.prefix(256))
        var row = Array(0...right.count)
        for (i, char) in left.enumerated() {
            var next = [i + 1] + Array(repeating: 0, count: right.count)
            for (j, other) in right.enumerated() {
                next[j + 1] = min(next[j] + 1, row[j + 1] + 1, row[j] + (char == other ? 0 : 1))
            }
            row = next
        }
        return 1 - Double(row[right.count]) / Double(max(left.count, right.count))
    }
    public static func candidates(for wanted: ImportTrack, in library: [Track]) -> [TrackMatch] {
        let title = normalize(wanted.title), artist = normalizeArtist(wanted.artist)
        guard !title.isEmpty else { return [] }
        return library.compactMap { track -> TrackMatch? in
            let localTitle = normalize(track.metadata.title), localArtist = normalizeArtist(track.metadata.artist)
            let titleScore = similarity(title, localTitle)
            guard titleScore >= 0.70 else { return nil }
            let artistScore: Double
            if artist.isEmpty { artistScore = 1 }
            else if localArtist.isEmpty { artistScore = 0.55 }
            else if artist == localArtist { artistScore = 1 }
            else if min(artist.count, localArtist.count) >= 2 && (artist.contains(localArtist) || localArtist.contains(artist)) { artistScore = 0.94 }
            else { artistScore = similarity(artist, localArtist) }
            // A perfect title alone must not match a completely different known artist.
            guard artist.isEmpty || localArtist.isEmpty || artistScore >= 0.45 else { return nil }
            let score = titleScore * 0.80 + artistScore * 0.20 + (track.isLossless ? 0.025 : 0)
            return score >= 0.83 ? TrackMatch(track: track, score: score) : nil
        }.sorted {
            if abs($0.score - $1.score) > 0.0001 { return $0.score > $1.score }
            return $0.track.url.path < $1.track.url.path
        }
    }
    public static func bestMatch(for track: ImportTrack, in library: [Track]) -> TrackMatch? { candidates(for: track, in: library).first }
}
