import Foundation

public struct LyricLine: Identifiable, Codable, Equatable, Sendable {
    public var id: Int
    public var time: Double
    public var text: String
    public init(id: Int, time: Double, text: String) { self.id = id; self.time = time; self.text = text }
}
public enum LRCParser {
    public static func parse(_ text: String) -> [LyricLine] {
        guard let regex = try? NSRegularExpression(pattern: "\\[(\\d{1,3}):([0-5]\\d)(?:[.:](\\d{1,3}))?\\]"),
              let enhanced = try? NSRegularExpression(pattern: "<\\d{1,3}:[0-5]\\d(?:[.:]\\d{1,3})?>") else { return [] }
        var offset = 0.0
        if let range = text.range(of: "\\[offset:[+-]?\\d+\\]", options: .regularExpression) {
            offset = (Double(text[range].dropFirst(8).dropLast()) ?? 0) / 1000
        }
        var entries: [(Double, String, Int)] = []
        for line in text.components(separatedBy: .newlines) {
            let matches = regex.matches(in: line, range: NSRange(line.startIndex..., in: line))
            let content = enhanced.stringByReplacingMatches(in: regex.stringByReplacingMatches(in: line, range: NSRange(line.startIndex..., in: line), withTemplate: ""),
                range: NSRange(location: 0, length: (regex.stringByReplacingMatches(in: line, range: NSRange(line.startIndex..., in: line), withTemplate: "") as NSString).length), withTemplate: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            for match in matches {
                func group(_ i: Int) -> String { Range(match.range(at: i), in: line).map { String(line[$0]) } ?? "" }
                let fraction = group(3)
                let time = (Double(group(1)) ?? 0) * 60 + (Double(group(2)) ?? 0) + (fraction.isEmpty ? 0 : (Double(fraction) ?? 0) / pow(10, Double(fraction.count))) + offset
                entries.append((max(0, time), content, entries.count))
            }
        }
        return entries.sorted { $0.0 == $1.0 ? $0.2 < $1.2 : $0.0 < $1.0 }.enumerated().map { LyricLine(id: $0.offset, time: $0.element.0, text: $0.element.1) }
    }
    public static func activeIndex(at time: Double, in lines: [LyricLine]) -> Int? {
        guard time.isFinite, !lines.isEmpty, time >= lines[0].time else { return nil }
        var low = 0, high = lines.count
        while low < high { let mid = (low + high) / 2; if lines[mid].time <= time { low = mid + 1 } else { high = mid } }
        return low - 1
    }
}
