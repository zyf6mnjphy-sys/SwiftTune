import Foundation
import AVFoundation
import AudioToolbox

public enum FilenameParser {
    public static func parse(_ filename: String) -> (title: String, artist: String) {
        let value = (filename as NSString).deletingPathExtension
            .replacingOccurrences(of: "^\\d{1,3}[.、 _]+", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        for separator in [" - ", " – ", " — ", "-"] {
            if let range = value.range(of: separator), range.lowerBound != value.startIndex {
                let artist = String(value[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
                let title = String(value[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                if !title.isEmpty { return (title, artist) }
            }
        }
        return (value, "")
    }
}

public struct AudioMetadataReader {
    public let paths: AppPaths
    public init(paths: AppPaths = .init()) { self.paths = paths }
    // Earlier scans cached duration but no audio format for mislabeled tracks.
    // Run the technical metadata check off the main actor, retaining IDs and edits.
    public static func resolvingMissingFormats(in tracks: [Track]) async -> [Track] {
        tracks.map { $0.resolvingMissingFormat() }
    }
    public func read(_ url: URL) async throws -> Track {
        try Task.checkCancellation()
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let fallback = FilenameParser.parse(url.lastPathComponent)
        var metadata = AudioMetadata(title: fallback.title, artist: fallback.artist)
        var artwork: Data?
        if url.pathExtension.lowercased() == "flac" {
            let flac = try FLACMetadataParser.parse(url: url)
            metadata.title = flac.comments["TITLE"] ?? metadata.title
            metadata.artist = flac.comments["ARTIST"] ?? flac.comments["ALBUMARTIST"] ?? metadata.artist
            metadata.album = flac.comments["ALBUM"] ?? ""
            metadata.year = Self.year(flac.comments["DATE"] ?? flac.comments["YEAR"] ?? "")
            metadata.genre = flac.comments["GENRE"] ?? ""
            metadata.embeddedLyrics = flac.comments["LYRICS"] ?? flac.comments["UNSYNCEDLYRICS"]
            metadata.sampleRate = flac.sampleRate; metadata.bitDepth = flac.bitDepth
            metadata.channels = flac.channels; metadata.duration = flac.duration; artwork = flac.artwork
            metadata.codec = "FLAC"
        } else {
            let asset = AVURLAsset(url: url)
            if let audioTrack = try? await asset.loadTracks(withMediaType: .audio).first,
               let rate = try? await audioTrack.load(.estimatedDataRate), rate.isFinite, rate > 0 {
                metadata.bitrate = Int(rate)
            }
            if let duration = try? await asset.load(.duration), duration.seconds.isFinite { metadata.duration = max(0, duration.seconds) }
            var items = (try? await asset.load(.commonMetadata)) ?? []
            for format in (try? await asset.load(.availableMetadataFormats)) ?? [] {
                items += (try? await asset.loadMetadata(for: format)) ?? []
            }
            for item in items {
                let key = item.commonKey?.rawValue ?? ""
                let identifier = item.identifier?.rawValue.lowercased() ?? ""
                if key == AVMetadataKey.commonKeyArtwork.rawValue {
                    if artwork == nil { artwork = try? await item.load(.dataValue) }
                    continue
                }
                guard let value = try? await item.load(.stringValue), !value.isEmpty else { continue }
                if key == AVMetadataKey.commonKeyTitle.rawValue { metadata.title = value }
                else if key == AVMetadataKey.commonKeyArtist.rawValue { metadata.artist = value }
                else if key == AVMetadataKey.commonKeyAlbumName.rawValue { metadata.album = value }
                // iTunes identifiers encode the copyright byte as %A9; compare typed identifiers.
                else if key == AVMetadataKey.commonKeyCreationDate.rawValue ||
                    [.iTunesMetadataReleaseDate, .id3MetadataYear, .id3MetadataRecordingTime].contains(item.identifier) { metadata.year = Self.year(value) }
                else if [.iTunesMetadataUserGenre, .iTunesMetadataPredefinedGenre, .id3MetadataContentType].contains(item.identifier) || identifier.contains("genre") { metadata.genre = value }
                else if [.iTunesMetadataLyrics, .id3MetadataUnsynchronizedLyric].contains(item.identifier) || identifier.contains("lyrics") { metadata.embeddedLyrics = value }
            }
            if !MislabeledAudio.resolve(&metadata, at: url), let audio = try? AVAudioFile(forReading: url) {
                metadata.sampleRate = Int(audio.fileFormat.sampleRate)
                metadata.channels = Int(audio.fileFormat.channelCount)
                let settings = audio.fileFormat.settings
                let format = audio.fileFormat.streamDescription.pointee.mFormatID
                metadata.codec = Self.codecName(format)
                metadata.bitDepth = (settings[AVLinearPCMBitDepthKey] as? Int) ?? 0
                if let format = settings[AVFormatIDKey] as? UInt32, format == kAudioFormatAppleLossless {
                    let hint = settings[AVEncoderBitDepthHintKey] as? Int ?? 16
                    metadata.bitDepth = hint
                }
                if metadata.duration <= 0 && audio.fileFormat.sampleRate > 0 { metadata.duration = Double(audio.length) / audio.fileFormat.sampleRate }
            }
        }
        if metadata.bitrate <= 0 && metadata.duration > 0 { metadata.bitrate = Int(Double(values.fileSize ?? 0) * 8 / metadata.duration) }
        if let artwork, artwork.count <= FLACMetadataParser.maximumMetadataBytes {
            try paths.prepare()
            let name = StableHash.string(url.standardizedFileURL.path) + ".image"
            let destination = paths.artwork.appendingPathComponent(name)
            try artwork.write(to: destination, options: .atomic)
            metadata.artworkPath = destination.path
        }
        return Track(url: url.standardizedFileURL, metadata: metadata, fileSize: Int64(values.fileSize ?? 0), modifiedAt: values.contentModificationDate ?? .distantPast)
    }
    static func codecName(_ format: AudioFormatID) -> String? {
        switch format {
        case kAudioFormatAppleLossless: return "ALAC"
        case kAudioFormatFLAC: return "FLAC"
        case kAudioFormatLinearPCM: return "PCM"
        case kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2: return "AAC"
        case kAudioFormatMPEGLayer3: return "MP3"
        case kAudioFormatOpus: return "OPUS"
        default: return nil
        }
    }
    public static func year(_ text: String) -> Int? {
        guard let range = text.range(of: "(?:19|20)\\d{2}", options: .regularExpression) else { return nil }
        return Int(text[range])
    }
}

public enum StableHash {
    public static func string(_ value: String) -> String {
        let hash = value.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
        return String(hash, radix: 16)
    }
}
