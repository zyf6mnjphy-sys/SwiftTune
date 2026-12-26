import Foundation

public struct MetadataEnricher {
    public let paths: AppPaths
    public let session: URLSession
    public init(paths: AppPaths = .init(), session: URLSession = .shared) { self.paths = paths; self.session = session }
    public func enrich(_ track: Track) async throws -> Track {
        struct Result: Decodable { var trackName: String?; var artistName: String?; var collectionName: String?; var releaseDate: String?; var primaryGenreName: String?; var artworkUrl100: String?; var trackViewUrl: URL? }
        struct Response: Decodable { var results: [Result] }
        var url = URLComponents(string: "https://itunes.apple.com/search")!
        var chosen: Result?
        // CN can return an empty catalogue for music. Try HK/US only when no confident match exists.
        for country in ["CN", "HK", "US"] {
            try Task.checkCancellation()
            url.queryItems = [URLQueryItem(name: "media", value: "music"), URLQueryItem(name: "entity", value: "song"), URLQueryItem(name: "country", value: country), URLQueryItem(name: "limit", value: "15"), URLQueryItem(name: "term", value: track.metadata.artist + " " + track.metadata.title)]
            let data = try await HTTPClient.data(for: HTTPClient.request(url.url!), session: session)
            let results = try JSONDecoder().decode(Response.self, from: data).results
            let candidates = results.compactMap { result -> (Result, Double)? in
                let titleScore = TrackMatcher.similarity(TrackMatcher.normalize(result.trackName ?? ""), TrackMatcher.normalize(track.metadata.title))
                let artistScore = TrackMatcher.similarity(TrackMatcher.normalizeArtist(result.artistName ?? ""), TrackMatcher.normalizeArtist(track.metadata.artist))
                guard titleScore >= 0.8, track.metadata.artist.isEmpty || artistScore >= 0.6 else { return nil }
                return (result, titleScore * 0.8 + artistScore * 0.2)
            }.sorted { $0.1 > $1.1 }
            if let match = candidates.first?.0 { chosen = match; break }
        }
        guard let match = chosen else { throw SwiftTuneError.message("iTunes 未找到可信的歌曲匹配。") }
        var updated = track
        if updated.metadata.album.isEmpty { updated.metadata.album = match.collectionName ?? "" }
        if updated.metadata.year == nil { updated.metadata.year = match.releaseDate.flatMap(AudioMetadataReader.year) }
        if updated.metadata.genre.isEmpty { updated.metadata.genre = match.primaryGenreName ?? "" }
        updated.metadata.storeURL = match.trackViewUrl
        if updated.metadata.artworkPath == nil, let art = match.artworkUrl100?.replacingOccurrences(of: "100x100bb", with: "600x600bb"), let artworkURL = URL(string: art) {
            let artwork = try await HTTPClient.data(for: HTTPClient.request(artworkURL), session: session)
            guard artwork.count <= 15_000_000 else { throw SwiftTuneError.message("封面文件过大") }
            try paths.prepare()
            let destination = paths.artwork.appendingPathComponent(track.id.uuidString + ".jpg")
            try artwork.write(to: destination, options: .atomic)
            updated.metadata.artworkPath = destination.path
        }
        updated.metadataEdited = true
        return updated
    }
}
