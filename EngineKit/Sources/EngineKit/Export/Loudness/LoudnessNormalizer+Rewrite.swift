import AVFoundation
import Foundation

extension LoudnessNormalizer {
    /// Writes `source` to `destination` with the picture copied sample for sample and the sound re-encoded to AAC
    /// with the gain (and the limiter when `limited`).
    static func rewrite(_ source: URL, to destination: URL, gainDB: Double, limited: Bool) async throws {
        let asset = AVURLAsset(url: source)
        guard let audio = try await asset.loadTracks(withMediaType: .audio).first else { return }
        let audioStart = try await audio.load(.timeRange).start
        let dataRate = try await audio.load(.estimatedDataRate)
        let writer = try AVAssetWriter(outputURL: destination, fileType: fileType(for: source))
        writer.shouldOptimizeForNetworkUse = true

        let copier: SampleCopier?
        if let video = try await asset.loadTracks(withMediaType: .video).first {
            let hint = try await video.load(.formatDescriptions).first
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: hint)
            input.transform = try await video.load(.preferredTransform)
            input.expectsMediaDataInRealTime = false
            writer.add(input)
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: video, outputSettings: nil)
            reader.add(output)
            copier = SampleCopier(reader: reader, output: output, input: input, writer: writer)
        } else {
            copier = nil
        }

        let bitrate = min(320_000, max(128_000, Int(dataRate > 0 ? dataRate : 192_000)))
        let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: bitrate
        ])
        audioInput.expectsMediaDataInRealTime = false
        writer.add(audioInput)

        guard writer.startWriting() else { throw writer.error ?? ExportError.exportFailed("Could not write the loudness pass") }
        writer.startSession(atSourceTime: .zero)

        // Both inputs are fed at once: the writer interleaves them and stalls one that runs too far ahead.
        async let picture: Void = copier?.run() ?? ()
        do {
            let format = try pcmFormat()
            var frames: Int64 = 0
            _ = try await process(source, gainDB: gainDB, limiter: limited ? makeLimiter() : nil) { chunk in
                guard !chunk.isEmpty else { return }
                let time = CMTimeAdd(audioStart, CMTime(value: frames, timescale: CMTimeScale(sampleRate)))
                let buffer = try sampleBuffer(chunk, format: format, at: time)
                while !audioInput.isReadyForMoreMediaData {
                    if writer.status == .failed || copier?.failed == true {
                        throw writer.error ?? ExportError.exportFailed("Loudness pass failed")
                    }
                    try await Task.sleep(nanoseconds: 2_000_000)
                }
                guard audioInput.append(buffer) else {
                    throw writer.error ?? ExportError.exportFailed("Could not append sound")
                }
                frames += Int64(chunk.count / 2)
            }
            audioInput.markAsFinished()
            try await picture
        } catch {
            writer.cancelWriting()
            _ = try? await picture
            throw error
        }
        await writer.finishWriting()
        if writer.status != .completed {
            throw writer.error ?? ExportError.exportFailed("Loudness pass did not finish")
        }
    }

    static func fileType(for url: URL) -> AVFileType {
        switch url.pathExtension.lowercased() {
        case "mov": return .mov
        case "m4v": return .m4v
        case "m4a": return .m4a
        default: return .mp4
        }
    }

    static func pcmFormat() throws -> CMAudioFormatDescription {
        var description = AudioStreamBasicDescription(
            mSampleRate: sampleRate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 8, mFramesPerPacket: 1, mBytesPerFrame: 8, mChannelsPerFrame: 2, mBitsPerChannel: 32,
            mReserved: 0)
        var format: CMAudioFormatDescription?
        let status = CMAudioFormatDescriptionCreate(
            allocator: nil, asbd: &description, layoutSize: 0, layout: nil,
            magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format)
        guard status == noErr, let format else { throw ExportError.exportFailed("Audio format (\(status))") }
        return format
    }

    static func sampleBuffer(_ chunk: [Float], format: CMAudioFormatDescription, at time: CMTime) throws -> CMSampleBuffer {
        let bytes = chunk.count * MemoryLayout<Float>.size
        var block: CMBlockBuffer?
        var status = CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: nil, blockLength: bytes, blockAllocator: nil, customBlockSource: nil,
            offsetToData: 0, dataLength: bytes, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
        guard status == kCMBlockBufferNoErr, let block else { throw ExportError.exportFailed("Audio block (\(status))") }
        status = chunk.withUnsafeBytes {
            guard let source = $0.baseAddress else { return kCMBlockBufferBadPointerParameterErr }
            return CMBlockBufferReplaceDataBytes(with: source, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes)
        }
        guard status == kCMBlockBufferNoErr else { throw ExportError.exportFailed("Audio copy (\(status))") }
        var buffer: CMSampleBuffer?
        status = CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: chunk.count / 2,
            presentationTimeStamp: time, packetDescriptions: nil, sampleBufferOut: &buffer)
        guard status == noErr, let buffer else { throw ExportError.exportFailed("Audio buffer (\(status))") }
        return buffer
    }
}

/// Copies one track's samples untouched from a reader to a writer input.
private final class SampleCopier: @unchecked Sendable {
    let reader: AVAssetReader
    let output: AVAssetReaderTrackOutput
    let input: AVAssetWriterInput
    let writer: AVAssetWriter
    private let lock = NSLock()
    private var didFail = false
    /// Read from the sound's loop, which would otherwise wait forever on a writer stalled for the picture.
    var failed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return didFail
    }

    init(reader: AVAssetReader, output: AVAssetReaderTrackOutput, input: AVAssetWriterInput, writer: AVAssetWriter) {
        self.reader = reader
        self.output = output
        self.input = input
        self.writer = writer
    }

    func run() async throws {
        do {
            try await copy()
        } catch {
            markFailed()
            throw error
        }
    }

    private func markFailed() {
        lock.lock()
        didFail = true
        lock.unlock()
    }

    private func copy() async throws {
        guard reader.startReading() else { throw reader.error ?? ExportError.exportFailed("Could not read the picture") }
        while let sample = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            while !input.isReadyForMoreMediaData {
                // A cancelled or failed writer never becomes ready again.
                guard writer.status == .writing else { throw writer.error ?? CancellationError() }
                try await Task.sleep(nanoseconds: 2_000_000)
            }
            guard input.append(sample) else { throw ExportError.exportFailed("Could not copy the picture") }
        }
        if reader.status == .failed { throw reader.error ?? ExportError.exportFailed("Picture read failed") }
        input.markAsFinished()
    }
}
