import Foundation
import AVFoundation

/// Core Audio can decode Ogg Opus even where AVAudioPlayer cannot open its container.
/// Only a disposable PCM playback cache is created; the library keeps the original Opus bytes.
public enum NativeAudioPreparation {
    public static func decode(_ source: URL) async throws -> URL {
        try Task.checkCancellation()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("SwiftTune-NativePlayback", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appendingPathComponent(UUID().uuidString + ".caf")
        do {
            let input = try AVAudioFile(forReading: source)
            let output = try AVAudioFile(forWriting: destination, settings: input.processingFormat.settings)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: 32768) else { throw SwiftTuneError.message("无法准备原生解码缓冲区。") }
            while input.framePosition < input.length {
                try Task.checkCancellation(); try input.read(into: buffer)
                guard buffer.frameLength > 0 else { break }; try output.write(from: buffer)
            }
            try Task.checkCancellation(); return destination
        } catch { try? FileManager.default.removeItem(at: destination); throw error }
    }
}
