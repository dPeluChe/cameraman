import AVFoundation
import Foundation

/// A loudness to deliver at, in integrated LUFS.
public enum LoudnessTarget: String, CaseIterable, Sendable {
    case web, podcast, broadcast

    public var lufs: Double {
        switch self {
        case .web: return -14
        case .podcast: return -16
        case .broadcast: return -23
        }
    }

    public var label: String {
        switch self {
        case .web: return "YouTube and web (−14 LUFS)"
        case .podcast: return "Podcast (−16 LUFS)"
        case .broadcast: return "Broadcast (−23 LUFS)"
        }
    }
}

/// Brings a finished export to a loudness target: the sound is measured, given the gain that reaches the target,
/// limited under the true-peak ceiling when that gain would clip, and written back with the picture copied as is.
public enum LoudnessNormalizer {
    /// What streaming services ask for, with room for the encoder's overshoot.
    public static let ceilingDBTP = -1.0
    /// The limiter works on samples; true peaks sit up to about 0.5 dB above them.
    static let sampleCeilingDB = ceilingDBTP - 0.5
    static let sampleRate = 48_000.0
    private static let maxGainDB = 30.0

    public struct Outcome: Sendable {
        public let before: LoudnessMeasurement
        public let after: LoudnessMeasurement?
        public let gainDB: Double
        public let limited: Bool
    }

    /// Measures a file's sound. Nil when it has none, or it is silent or under 400 ms.
    public static func measure(_ url: URL) async throws -> LoudnessMeasurement? {
        try await process(url, gainDB: 0, limiter: nil, into: nil)
    }

    /// Rewrites `url` in place at `targetLUFS`. Nil when there is nothing to change (no sound, or already within
    /// 0.2 dB with no peak over the ceiling).
    @discardableResult
    public static func normalize(_ url: URL, to targetLUFS: Double) async throws -> Outcome? {
        guard let before = try await measure(url) else { return nil }
        var gain = min(maxGainDB, max(-maxGainDB, targetLUFS - before.integratedLUFS))
        let limited = before.truePeakDB + gain > ceilingDBTP
        if !limited, abs(gain) < 0.2 { return nil }
        if limited {
            // Limiting takes some loudness off and making it up gives the limiter more to do: a few rounds settle it.
            for _ in 0..<3 {
                guard let trial = try await process(url, gainDB: gain, limiter: makeLimiter(), into: nil) else { break }
                let short = targetLUFS - trial.integratedLUFS
                if abs(short) < 0.2 { break }
                gain = min(maxGainDB, gain + short)
            }
        }
        let output = url.deletingLastPathComponent()
            .appendingPathComponent(".loudness-\(UUID().uuidString).\(url.pathExtension)")
        defer { try? FileManager.default.removeItem(at: output) }
        try await rewrite(url, to: output, gainDB: gain, limited: limited)
        _ = try FileManager.default.replaceItemAt(url, withItemAt: output)
        let after = try await measure(url)
        return Outcome(before: before, after: after, gainDB: gain, limited: limited)
    }

    static func makeLimiter() -> PeakLimiter {
        PeakLimiter(ceilingDB: sampleCeilingDB, sampleRate: sampleRate)
    }

    static var pcmSettings: [String: Any] {
        [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 2,
         AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false,
         AVLinearPCMIsNonInterleaved: false]
    }

    /// Reads the sound as 48 kHz stereo floats with the gain and limiter applied, measuring what comes out and, when
    /// `sink` is given, handing each processed chunk to it.
    static func process(
        _ url: URL, gainDB: Double, limiter: PeakLimiter?, into sink: (([Float]) async throws -> Void)?
    ) async throws -> LoudnessMeasurement? {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return nil }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: pcmSettings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? ExportError.assetNotReadable(url.lastPathComponent) }

        var meter = LoudnessMeter(sampleRate: sampleRate)
        var limiter = limiter
        let gain = Float(pow(10, gainDB / 20))
        var skip = (limiter?.delay ?? 0) * 2
        func take(_ chunk: inout [Float]) async throws {
            if gain != 1 { for i in chunk.indices { chunk[i] *= gain } }
            limiter?.process(&chunk)
            // The limiter's lead-in silence is dropped so the sound stays in time with the picture.
            if skip > 0 {
                let drop = min(skip, chunk.count)
                chunk.removeFirst(drop)
                skip -= drop
            }
            chunk.withUnsafeBufferPointer { meter.add($0) }
            try await sink?(chunk)
        }
        while let buffer = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            var chunk = try floats(in: buffer)
            try await take(&chunk)
        }
        if reader.status == .failed { throw reader.error ?? ExportError.assetNotReadable(url.lastPathComponent) }
        if var tail = limiter?.flush() { try await take(&tail) }
        return meter.finish()
    }

    static func floats(in buffer: CMSampleBuffer) throws -> [Float] {
        guard let block = CMSampleBufferGetDataBuffer(buffer) else { return [] }
        let length = CMBlockBufferGetDataLength(block)
        guard length >= MemoryLayout<Float>.size else { return [] }
        var chunk = [Float](repeating: 0, count: length / MemoryLayout<Float>.size)
        let status = chunk.withUnsafeMutableBytes {
            guard let destination = $0.baseAddress else { return kCMBlockBufferBadPointerParameterErr }
            return CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: destination)
        }
        guard status == kCMBlockBufferNoErr else { throw ExportError.exportFailed("Could not read the sound (\(status))") }
        return chunk
    }
}
