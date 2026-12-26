import Foundation

public struct TracklistContext: Equatable, Sendable {
    public var year: Int?
    public var era: String?
    public var genre: String
}

public enum TracklistParser {
    private static let timePattern = "(?<![\\d:])(?:\\d{1,2}:)?\\d{1,3}:[0-5]\\d(?:[.,]\\d{1,3})?(?![\\d:])"
    private static let artists: Set<String> = ["周杰伦", "邓紫棋", "刘若英", "王菲", "陈奕迅", "林俊杰", "孙燕姿", "张学友", "刘德华", "郭富城", "黎明", "张国荣", "谭咏麟", "Beyond", "伍佰", "张惠妹", "陶喆", "李荣浩", "许嵩", "许巍", "赵雷", "朴树", "陈百强", "梅艳芳", "李宗盛", "罗大佑", "莫文蔚", "任贤齐", "张信哲", "齐秦", "七叔", "七叔（叶泽浩）", "郑智化", "小虎队", "王杰", "孟庭苇", "黄家驹", "李克勤", "容祖儿"]
    public static func inferContext(title: String, tags: [String] = []) -> TracklistContext {
        let combined = ([title] + tags).joined(separator: " ")
        let year = AudioMetadataReader.year(combined)
        var era = year.map { "\($0 / 10 * 10)年代" }
        if era == nil, let range = combined.range(of: "(?:[5-9]0|00|10|20)(?=年代|后|s)", options: .regularExpression), let decade = Int(combined[range]) {
            era = "\(decade < 30 ? 2000 + decade : 1900 + decade)年代"
        }
        let themes = ["粤语", "华语", "摇滚", "民谣", "流行", "爵士", "古典", "电子", "说唱", "轻音乐", "纯音乐", "怀旧", "治愈", "动漫", "国风", "R&B", "City Pop"]
        let genre = themes.filter { combined.localizedCaseInsensitiveContains($0) }.joined(separator: " · ")
        return TracklistContext(year: year, era: era, genre: genre)
    }
    public static func parse(video: VideoInfo, additionalText: String = "") -> [ImportTrack] {
        let context = inferContext(title: video.title, tags: video.tags)
        var result: [ImportTrack] = []
        if !video.chapters.isEmpty {
            result = video.chapters.map {
                let pair = songPair($0.title)
                return ImportTrack(title: pair.title, artist: pair.artist, year: context.year, genre: context.genre,
                                   startSeconds: $0.start, endSeconds: $0.end, sourceURL: video.sourceURL)
            }
        } else if video.pages.count > 1 {
            result = video.pages.map {
                let pair = songPair($0.title)
                var components = video.sourceURL.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
                components?.queryItems = [URLQueryItem(name: "p", value: String($0.index))]
                return ImportTrack(title: pair.title, artist: pair.artist, year: context.year, genre: context.genre,
                                   startSeconds: 0, endSeconds: $0.duration > 0 ? $0.duration : nil,
                                   notes: "分 P · \($0.index)", sourceURL: components?.url)
            }
            return result
        } else {
            result = parse(text: video.description + "\n" + additionalText, context: context)
            for index in result.indices { result[index].sourceURL = video.sourceURL }
        }
        return inferEnds(result, duration: video.duration)
    }
    public static func parse(text: String, context: TracklistContext? = nil) -> [ImportTrack] {
        let context = context ?? inferContext(title: text)
        guard let timeRegex = try? NSRegularExpression(pattern: timePattern) else { return [] }
        var rows: [ImportTrack] = []
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, line.count < 2000 else { continue }
            let range = NSRange(line.startIndex..., in: line)
            let matches = timeRegex.matches(in: line, range: range)
            var start: Double?, end: Double?, label = line
            if let first = matches.first, let r = Range(first.range, in: line) {
                start = TimeText.parse(String(line[r]).replacingOccurrences(of: ",", with: "."))
                var remove = first.range
                if matches.count >= 2, let second = Range(matches[1].range, in: line) {
                    let between = String(line[r.upperBound..<second.lowerBound])
                    if between.range(of: "^[\\s\\]\\[（）()]*[-–—~～至][\\s\\]\\[（）()]*$", options: .regularExpression) != nil {
                        end = TimeText.parse(String(line[second]).replacingOccurrences(of: ",", with: "."))
                        remove = NSUnionRange(remove, matches[1].range)
                    }
                }
                if let r = Range(remove, in: label) { label.removeSubrange(r) }
            }
            let numbered = line.range(of: "^\\s*(?:\\d{1,3}\\s*[.、．)）:：]|[-•·*]\\s)", options: .regularExpression) != nil
            guard start != nil || numbered else { continue }
            label = stripNumber(label).trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "[]【】()（）-–—~～|:：")))
            guard !label.isEmpty else { continue }
            guard label.range(of: "^(?:总时长|时长|播放时间|视频时长|感谢|点赞|关注|订阅)", options: .regularExpression) == nil else { continue }
            let pair = songPair(label)
            guard !pair.title.isEmpty else { continue }
            rows.append(ImportTrack(title: pair.title, artist: pair.artist, year: context.year, genre: context.genre,
                                    startSeconds: start, endSeconds: end))
        }
        return inferEnds(rows)
    }
    public static func inferEnds(_ tracks: [ImportTrack], duration: Double = 0) -> [ImportTrack] {
        var tracks = tracks
        let timed = tracks.indices.filter { tracks[$0].startSeconds != nil }.sorted { tracks[$0].startSeconds! < tracks[$1].startSeconds! }
        for (position, index) in timed.enumerated() where tracks[index].endSeconds == nil {
            let start = tracks[index].startSeconds ?? 0
            let next = timed.dropFirst(position + 1).first { (tracks[$0].startSeconds ?? 0) > start }
            if let next { tracks[index].endSeconds = tracks[next].startSeconds }
            else if duration > start { tracks[index].endSeconds = duration }
        }
        return tracks
    }
    public static func songPair(_ raw: String) -> (title: String, artist: String) {
        let text = stripNumber(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        if let left = text.firstIndex(of: "《"), let right = text[left...].firstIndex(of: "》") {
            let title = String(text[text.index(after: left)..<right])
            let artist = (String(text[..<left]) + " " + String(text[text.index(after: right)...]))
                .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "-–—/：:")))
            return (title, artist)
        }
        for separator in [" - ", " – ", " — ", " -", "- ", "-", " / ", "｜", "|", "—"] {
            if let range = text.range(of: separator) {
                let first = String(text[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
                let second = String(text[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                guard !first.isEmpty, !second.isEmpty else { continue }
                if artists.contains(second) || (artists.contains(TrackMatcher.normalizeArtist(second)) && !artists.contains(first)) {
                    return (first, second)
                }
                return (second, first)
            }
        }
        return (text, "")
    }
    private static func stripNumber(_ text: String) -> String {
        text.replacingOccurrences(of: "^\\s*(?:\\d{1,3}\\s*[.、．)）:：]\\s*|[-•·*]\\s+)", with: "", options: .regularExpression)
    }
}
