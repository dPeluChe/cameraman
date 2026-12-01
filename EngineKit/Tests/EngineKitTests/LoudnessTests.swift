import AVFoundation
import CoreImage
import XCTest
@testable import EngineKit

final class LoudnessTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("loudness-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func testStereoSineReadsItsLevel() {
        // BS.1770: a 997 Hz sine at full scale in both channels of a stereo pair is about 0 LUFS.
        var meter = LoudnessMeter(sampleRate: 48_000)
        let samples = sine(amplitude: 0.1, seconds: 3)
        samples.withUnsafeBufferPointer { meter.add($0) }
        let result = meter.finish()
        XCTAssertEqual(result?.integratedLUFS ?? 0, -20, accuracy: 0.15)
        XCTAssertEqual(result?.samplePeakDB ?? 0, -20, accuracy: 0.05)
    }

    func testSilenceHasNoLoudness() {
        var meter = LoudnessMeter(sampleRate: 48_000)
        let samples = [Float](repeating: 0, count: 48_000 * 2)
        samples.withUnsafeBufferPointer { meter.add($0) }
        XCTAssertNil(meter.finish())
    }

    func testLimiterKeepsEveryFrameUnderTheCeiling() {
        var limiter = PeakLimiter(ceilingDB: -1.5, sampleRate: 48_000)
        var samples = (0..<96_000).map { i -> Float in
            let burst: Float = (i / 4_000) % 3 == 0 ? 1.8 : 0.3
            return burst * sin(Float(i / 2) * 0.07)
        }
        limiter.process(&samples)
        let ceiling = Float(pow(10, -1.5 / 20))
        XCTAssertLessThanOrEqual(samples.map(abs).max() ?? 0, ceiling + 1e-5)
    }

    func testNormalizeQuietExportToWebTarget() async throws {
        let url = folder.appendingPathComponent("quiet.mov")
        try await writeClip(to: url, amplitude: 0.05)
        let outcome = try await LoudnessNormalizer.normalize(url, to: LoudnessTarget.web.lufs)
        let after = try XCTUnwrap(outcome?.after)
        XCTAssertEqual(after.integratedLUFS, -14, accuracy: 0.5)
        XCTAssertLessThanOrEqual(after.truePeakDB, LoudnessNormalizer.ceilingDBTP + 0.3)
        let asset = AVURLAsset(url: url)
        let video = try await asset.loadTracks(withMediaType: .video)
        XCTAssertEqual(video.count, 1, "the picture is kept")
        let duration = try await asset.load(.duration).seconds
        XCTAssertEqual(duration, 2, accuracy: 0.1)
    }

    func testPeakyExportIsLimitedUnderTheCeiling() async throws {
        let url = folder.appendingPathComponent("peaky.mov")
        try await writeClip(to: url, amplitude: 0.05, spikes: true)
        let normalized = try await LoudnessNormalizer.normalize(url, to: LoudnessTarget.web.lufs)
        let outcome = try XCTUnwrap(normalized)
        XCTAssertTrue(outcome.limited)
        let after = try XCTUnwrap(outcome.after)
        XCTAssertLessThanOrEqual(after.truePeakDB, LoudnessNormalizer.ceilingDBTP + 0.3)
        XCTAssertEqual(after.integratedLUFS, -14, accuracy: 1)
    }

    func testAlreadyOnTargetIsLeftAlone() async throws {
        let url = folder.appendingPathComponent("fine.m4a")
        // -14 LUFS stereo sine: amplitude 10^(-14/20).
        try await writeClip(to: url, amplitude: Float(pow(10, -14.0 / 20)))
        let before = try await LoudnessNormalizer.measure(url)
        let outcome = try await LoudnessNormalizer.normalize(url, to: before?.integratedLUFS ?? -14)
        XCTAssertNil(outcome)
    }

    // MARK: - Fixtures

    private func sine(amplitude: Float, seconds: Double, spikes: Bool = false) -> [Float] {
        let frames = Int(48_000 * seconds)
        var samples = [Float](repeating: 0, count: frames * 2)
        for i in 0..<frames {
            var v = amplitude * sin(2 * .pi * 997 * Float(i) / 48_000)
            // A loud click every half second: what makes a plain gain clip.
            if spikes, i % 24_000 < 48 { v = 0.9 * sin(2 * .pi * 2_000 * Float(i) / 48_000) }
            samples[2 * i] = v
            samples[2 * i + 1] = v
        }
        return samples
    }

    private func writeClip(to url: URL, amplitude: Float, spikes: Bool = false) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: LoudnessNormalizer.fileType(for: url))
        let withPicture = url.pathExtension != "m4a"
        // Uncompressed frames, no encoder: CI's virtual Macs hang on the hardware H.264 one.
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: nil)
        let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 192_000
        ])
        if withPicture { writer.add(video) }
        writer.add(audio)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)

        var pixels: CVPixelBuffer?
        CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_32BGRA, nil, &pixels)
        let frame = try XCTUnwrap(pixels)
        CIContext().render(CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: 320, height: 180)), to: frame)
        var frameFormat: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: frame, formatDescriptionOut: &frameFormat)
        let pictureFormat = try XCTUnwrap(frameFormat)
        let format = try LoudnessNormalizer.pcmFormat()
        let sound = sine(amplitude: amplitude, seconds: 2, spikes: spikes)
        let step = 4_800
        var nextFrame = withPicture ? 0 : 20, nextChunk = 0
        let deadline = Date().addingTimeInterval(30)
        // Each input is fed when it is ready: waiting for both at once can stall the writer.
        while nextFrame < 20 || nextChunk < 20 {
            var fed = false
            if nextFrame < 20, video.isReadyForMoreMediaData {
                var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 10),
                                                presentationTimeStamp: CMTime(value: CMTimeValue(nextFrame), timescale: 10),
                                                decodeTimeStamp: .invalid)
                var sample: CMSampleBuffer?
                CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: frame, formatDescription: pictureFormat,
                                                         sampleTiming: &timing, sampleBufferOut: &sample)
                video.append(try XCTUnwrap(sample))
                nextFrame += 1
                fed = true
            }
            if nextChunk < 20, audio.isReadyForMoreMediaData {
                let chunk = Array(sound[(nextChunk * step * 2)..<((nextChunk + 1) * step * 2)])
                let time = CMTime(value: CMTimeValue(nextChunk * step), timescale: 48_000)
                audio.append(try LoudnessNormalizer.sampleBuffer(chunk, format: format, at: time))
                nextChunk += 1
                fed = true
            }
            if !fed {
                guard Date() < deadline, writer.status == .writing else {
                    throw NSError(domain: "LoudnessTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "The fixture writer stalled: \(String(describing: writer.error))"])
                }
                try await Task.sleep(nanoseconds: 2_000_000)
            }
        }
        if withPicture { video.markAsFinished() }
        audio.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed, String(describing: writer.error))
    }
}
