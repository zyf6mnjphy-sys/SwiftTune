import Foundation

public struct ArchiveAudioSearch: Sendable {
    public let session: URLSession
    public init(session: URLSession = .shared) { self.session = session }
    public static func searchURL(_ query: String) -> URL {
        let terms = query.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.prefix(12)
        let quoted = terms.map { "\"" + $0.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\"" }.joined(separator: " AND ")
        var url = URLComponents(string: "https://archive.org/advancedsearch.php")!
        url.queryItems = [.init(name: "q", value: "(mediatype:audio OR mediatype:etree) AND (format:Flac OR format:WAVE) AND (\(quoted)) AND -access-restricted-item:true"),
                          .init(name: "output", value: "json"), .init(name: "rows", value: "4"),
                          .init(name: "fl[]", value: "identifier"), .init(name: "fl[]", value: "title")]
        return url.url!
    }
    public static func metadataURL(_ identifier: String) -> URL { URL(string: "https://archive.org/metadata/")!.appendingPathComponent(identifier) }
    public static func identifiers(_ data: Data) throws -> [String] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let response = root["response"] as? [String: Any], let docs = response["docs"] as? [[String: Any]] else { throw SwiftTuneError.message("Archive 搜索未返回有效 JSON。") }
        return Array(docs.compactMap { $0["identifier"] as? String }.filter { !$0.isEmpty && !$0.contains("/") && $0 != ".." }.prefix(4))
    }
    public static func candidates(_ data: Data, identifier: String, originalDuration: Double) throws -> [QualityCandidate] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any], let metadata = root["metadata"] as? [String: Any],
              let files = root["files"] as? [[String: Any]] else { throw SwiftTuneError.message("Archive 项目没有可读取的音频文件列表。") }
        func flag(_ value: Any?) -> Bool { (value as? Bool) == true || (value as? String)?.lowercased() == "true" || (value as? String) == "1" }
        guard !flag(root["is_dark"]), !flag(root["is_restricted"]), !flag(metadata["access-restricted-item"]) else { return [] }
        let uploader = (metadata["creator"] as? String) ?? (metadata["creator"] as? [String])?.joined(separator: " / ") ?? "Internet Archive"
        return files.compactMap { file -> QualityCandidate? in
            guard let name = file["name"] as? String, !name.hasPrefix("/"), !name.split(separator: "/").contains(".."),
                  !flag(file["private"]), ["flac", "wav", "wave"].contains((name as NSString).pathExtension.lowercased()) else { return nil }
            let original = file["original"] as? String ?? ""
            // Do not promote a FLAC derivative explicitly created from a compressed source.
            if ["mp3", "m4a", "aac", "opus", "ogg"].contains((original as NSString).pathExtension.lowercased()) { return nil }
            let url = URL(string: "https://archive.org/download/")!.appendingPathComponent(identifier).appendingPathComponent(name)
            let title = file["title"] as? String ?? FilenameParser.parse(name).title
            let duration = (file["length"] as? String).flatMap(TimeText.parse) ?? PublicAudioSearch.number(file["length"])
            var row = QualityCandidate(title: title, uploader: uploader, sourceURL: url, duration: duration,
                audioCodec: (name as NSString).pathExtension.lowercased() == "flac" ? "FLAC" : "PCM", fileSizeBytes: Int64(PublicAudioSearch.number(file["size"])),
                queryVariant: metadata["title"] as? String ?? "Archive", originalDuration: originalDuration, source: .archiveOrg)
            row.directAudioURL = url; return row
        }
    }
    public func search(query: String, original: Track) async throws -> [QualityCandidate] {
        let data = try await HTTPClient.data(for: HTTPClient.request(Self.searchURL(query), timeout: 12), session: session)
        let ids = try Self.identifiers(data)
        return try await withThrowingTaskGroup(of: [QualityCandidate].self) { group in
            for id in ids {
                group.addTask {
                    let data = try await HTTPClient.data(for: HTTPClient.request(Self.metadataURL(id), timeout: 12), session: session)
                    return try Self.candidates(data, identifier: id, originalDuration: original.metadata.duration)
                }
            }
            var rows: [QualityCandidate] = [], failures = 0
            while !group.isEmpty {
                do { if let batch = try await group.next() { rows += batch } } catch { failures += 1 }
            }
            try Task.checkCancellation()
            if rows.isEmpty && failures > 0 { throw SwiftTuneError.message("Archive 项目信息暂不可用。") }
            return Array(QualityRelevance.filter(rows, original: original).prefix(12))
        }
    }
}
