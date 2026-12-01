import AVFoundation
import CoreImage
import XCTest
@testable import EngineKit

final class FrameGrabTests: XCTestCase {
    func testReadsAFrame() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("grab-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try await writeMovie(to: url)
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        let image = try await FrameGrab.image(generator, at: CMTime(value: 5, timescale: 10))
        XCTAssertEqual(image.width, 320)
    }

    func testGivesUpWhenNoFrameComes() async {
        let timedOut = expectation(description: "the hung read is cancelled")
        let start = Date()
        do {
            let _: Int = try await FrameGrab.deadline(0.2, onTimeout: { timedOut.fulfill() }) { _ in }
            XCTFail("a read that never reports must time out")
        } catch {
            XCTAssertTrue(error is FrameGrab.TimedOut)
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
        await fulfillment(of: [timedOut], timeout: 1)
    }

    func testALateFrameIsDropped() async throws {
        nonisolated(unsafe) var report: (@Sendable (Result<Int, Error>) -> Void)?
        do {
            let _: Int = try await FrameGrab.deadline(0.1, onTimeout: {}) { report = $0 }
            XCTFail("expected a timeout")
        } catch {
            XCTAssertTrue(error is FrameGrab.TimedOut)
        }
        report?(.success(1))
    }

    func testTheFirstReportWins() async throws {
        let value: Int = try await FrameGrab.deadline(5, onTimeout: { XCTFail("no timeout") }) { finish in
            finish(.success(7))
            finish(.success(8))
        }
        XCTAssertEqual(value, 7)
    }

    func testCancellingTheCallerStopsWaiting() async {
        let start = Date()
        let task = Task<Int, Error> {
            try await FrameGrab.deadline(5, onTimeout: {}) { _ in }
        }
        try? await Task.sleep(nanoseconds: 50_000_000)
        task.cancel()
        let result = await task.result
        XCTAssertThrowsError(try result.get()) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertLessThan(Date().timeIntervalSince(start), 1, "a cancelled caller doesn't wait for the deadline")
    }

    func testAlreadyCancelledCallerReturnsAtOnce() async {
        let task = Task<Int, Error> {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await FrameGrab.deadline(5, onTimeout: {}) { _ in XCTFail("not started once cancelled") }
        }
        let result = await task.result
        XCTAssertThrowsError(try result.get()) { XCTAssertTrue($0 is CancellationError) }
    }

    // Uncompressed frames, no encoder: CI's virtual Macs hang on the hardware H.264 one.
    private func writeMovie(to url: URL) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: nil)
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        var pixels: CVPixelBuffer?
        CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_32BGRA, nil, &pixels)
        let frame = try XCTUnwrap(pixels)
        CIContext().render(CIImage(color: .green).cropped(to: CGRect(x: 0, y: 0, width: 320, height: 180)), to: frame)
        var formatOut: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: frame, formatDescriptionOut: &formatOut)
        let format = try XCTUnwrap(formatOut)
        for index in 0..<10 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 10),
                                            presentationTimeStamp: CMTime(value: CMTimeValue(index), timescale: 10),
                                            decodeTimeStamp: .invalid)
            var sample: CMSampleBuffer?
            CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: frame, formatDescription: format,
                                                     sampleTiming: &timing, sampleBufferOut: &sample)
            input.append(try XCTUnwrap(sample))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
    }
}
