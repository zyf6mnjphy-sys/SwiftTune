import AVFoundation
import AudioToolbox
import Foundation
import Darwin

/// An M4A saved with an MP3 suffix can either fail to open or appear to be a
/// few milliseconds of MPEG audio. Choose the container before decoding.
enum MislabeledAudio {
    private static func hasMPEG4Header(_ url: URL) -> Bool {
        guard url.isFileURL, url.pathExtension.lowercased() == "mp3",
              let file = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? file.close() }
        guard let header = try? file.read(upToCount: 12), header.count == 12 else { return false }
        return header[4..<8].elementsEqual("ftyp".utf8)
    }

    static func player(for url: URL) throws -> AVAudioPlayer {
        guard hasMPEG4Header(url) else { return try AVAudioPlayer(contentsOf: url) }
        return try AVAudioPlayer(contentsOf: url, fileTypeHint: AVFileType.m4a.rawValue)
    }

    /// Use Core Audio's verified format, not the extension or an MP3 decoder's
    /// guess. Do not rename or transcode the user's synced file.
    static func resolve(_ metadata: inout AudioMetadata, at url: URL) -> Bool {
        guard hasMPEG4Header(url) else { return false }
        var file: AudioFileID?
        guard AudioFileOpenURL(url as CFURL, .readPermission, kAudioFileM4AType, &file) == noErr,
              let file else { return false }
        defer { AudioFileClose(file) }
        var type: AudioFileTypeID = 0
        var size = UInt32(MemoryLayout.size(ofValue: type))
        guard AudioFileGetProperty(file, kAudioFilePropertyFileFormat, &size, &type) == noErr,
              type == kAudioFileM4AType else { return false }
        var stream = AudioStreamBasicDescription()
        size = UInt32(MemoryLayout.size(ofValue: stream))
        guard AudioFileGetProperty(file, kAudioFilePropertyDataFormat, &size, &stream) == noErr,
              let rate = Int(exactly: stream.mSampleRate), rate > 0, stream.mChannelsPerFrame > 0 else { return false }
        metadata.container = "M4A"
        metadata.sampleRate = rate
        metadata.channels = Int(stream.mChannelsPerFrame)
        metadata.codec = AudioMetadataReader.codecName(stream.mFormatID)
        var duration = 0.0
        size = UInt32(MemoryLayout.size(ofValue: duration))
        if AudioFileGetProperty(file, kAudioFilePropertyEstimatedDuration, &size, &duration) == noErr,
           duration.isFinite, duration > 0 { metadata.duration = duration }
        return true
    }
}

extension Track {
    func resolvingMissingFormat() -> Track {
        // Loading a cached library must not hydrate cloud placeholders.
        guard metadata.codec == nil, metadata.container == nil, url.isFileURL,
              url.pathExtension.lowercased() == "mp3" else { return self }
        var info = stat()
        guard stat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_flags & UInt32(SF_DATALESS) == 0 else { return self }
        var track = self
        if MislabeledAudio.resolve(&track.metadata, at: url), track.metadata.duration > 0 {
            let bitrate = (Double(info.st_size) * 8 / track.metadata.duration).rounded(.towardZero)
            track.metadata.bitrate = Int(exactly: bitrate) ?? metadata.bitrate
        }
        return track
    }
}
