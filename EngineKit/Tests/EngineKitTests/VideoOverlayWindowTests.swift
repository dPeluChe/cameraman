import AVFoundation
import CoreImage
import XCTest
@testable import EngineKit

/// An imported clip shows only inside its timeline window: past the end of its track, AVFoundation still hands the
/// compositor the clip's last frame, which was drawn over the whole canvas until the video ended.
final class VideoOverlayWindowTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("OverlayWindow_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testClipShowsOnlyInsideItsWindow() async throws {
        let screen = directory.appendingPathComponent("screen.mov")
        let clip = directory.appendingPathComponent("clip.mov")
        try await writeMovie(to: screen, color: CIColor(red: 1, green: 0, blue: 0), frames: 20)
        try await writeMovie(to: clip, color: CIColor(red: 0, green: 1, blue: 0), frames: 5)

        let composition = AVMutableComposition()
        let screenID = try await addTrack(screen, to: composition, at: .zero)
        let clipID = try await addTrack(clip, to: composition, at: .zero)
        let canvas = CGSize(width: 320, height: 180)
        let videoComposition = AVMutableVideoComposition()
        videoComposition.customVideoCompositorClass = MaskedVideoCompositor.self
        videoComposition.renderSize = canvas
        videoComposition.frameDuration = CMTime(value: 1, timescale: 10)
        videoComposition.instructions = [MaskedVideoCompositionInstruction(
            timeRange: CMTimeRange(start: .zero, duration: composition.duration),
            screenTrackID: screenID, cameraTrackID: nil, renderSize: canvas,
            screenTransform: .identity, cameraTransform: nil, cameraRect: nil,
            maskShape: .none, cornerRadius: 0, layoutType: "fullscreen",
            videoOverlays: [.init(trackID: clipID, opacity: 1, clipWindows: [.init(start: 0, end: 0.5, position: nil)])]
        )]

        let generator = AVAssetImageGenerator(asset: composition)
        generator.videoComposition = videoComposition
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let center = { (seconds: Double) async throws in
            let frame = try await FrameGrab.image(generator, at: CMTime(seconds: seconds, preferredTimescale: 600))
            return MotionTestSupport.pixel(frame, x: frame.width / 2, y: frame.height / 2)
        }

        // Frames in order, the way an export pulls them.
        let reader = try AVAssetReader(asset: composition)
        let output = AVAssetReaderVideoCompositionOutput(
            videoTracks: try await composition.loadTracks(withMediaType: .video),
            videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        output.videoComposition = videoComposition
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var greenAfterWindow = 0
        while let sample = output.copyNextSampleBuffer() {
            let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            guard time >= 0.5, let pixels = CMSampleBufferGetImageBuffer(sample),
                  let image = SharedRenderContext.context.createCGImage(CIImage(cvPixelBuffer: pixels), from: CGRect(origin: .zero, size: canvas))
            else { continue }
            if MotionTestSupport.pixel(image, x: 160, y: 90).g > 200 { greenAfterWindow += 1 }
        }
        XCTAssertEqual(greenAfterWindow, 0, "an export must not hold the clip's last frame")

        let inside = try await center(0.25)
        XCTAssertGreaterThan(inside.g, 200, "the clip inside its window")
        let after = try await center(1.5)
        XCTAssertGreaterThan(after.r, 200, "the screen after the clip ends")
        XCTAssertLessThan(after.g, 60, "no frozen last frame of the clip")
    }

    /// Frames render in parallel: stopping halfway must finish every request, or the reader hangs.
    func testStoppingHalfwayDoesNotHangTheNextRead() async throws {
        let screen = directory.appendingPathComponent("screen.mov")
        try await writeMovie(to: screen, color: CIColor(red: 1, green: 0, blue: 0), frames: 40)
        let composition = AVMutableComposition()
        let screenID = try await addTrack(screen, to: composition, at: .zero)
        let canvas = CGSize(width: 1920, height: 1080)
        let videoComposition = AVMutableVideoComposition()
        videoComposition.customVideoCompositorClass = MaskedVideoCompositor.self
        videoComposition.renderSize = canvas
        videoComposition.frameDuration = CMTime(value: 1, timescale: 10)
        videoComposition.instructions = [MaskedVideoCompositionInstruction(
            timeRange: CMTimeRange(start: .zero, duration: composition.duration),
            screenTrackID: screenID, cameraTrackID: nil, renderSize: canvas,
            screenTransform: .identity, cameraTransform: nil, cameraRect: nil,
            maskShape: .none, cornerRadius: 0, layoutType: "fullscreen")]
        let tracks = try await composition.loadTracks(withMediaType: .video)

        func read(upTo limit: Int) throws -> [Double] {
            let reader = try AVAssetReader(asset: composition)
            let output = AVAssetReaderVideoCompositionOutput(
                videoTracks: tracks, videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
            output.videoComposition = videoComposition
            reader.add(output)
            XCTAssertTrue(reader.startReading())
            var times: [Double] = []
            while times.count < limit, let sample = output.copyNextSampleBuffer() {
                times.append(CMSampleBufferGetPresentationTimeStamp(sample).seconds)
            }
            reader.cancelReading()
            return times
        }
        let finished = expectation(description: "every read returns")
        nonisolated(unsafe) let readAll = { () throws -> [Double] in
            for stop in 1...8 { _ = try read(upTo: stop) }
            return try read(upTo: .max)
        }
        nonisolated(unsafe) var times: [Double] = []
        DispatchQueue.global().async {
            times = (try? readAll()) ?? []
            finished.fulfill()
        }
        await fulfillment(of: [finished], timeout: 30)
        XCTAssertEqual(times.count, 40)
        XCTAssertEqual(times, times.sorted(), "frames arrive in order")
    }

    func testAtACutTheNextClipOwnsTheFrame() {
        let left = CGRect(x: 0, y: 0, width: 0.5, height: 1)
        let right = CGRect(x: 0.5, y: 0, width: 0.5, height: 1)
        let source = MaskedVideoCompositionInstruction.VideoOverlaySource(trackID: 1, opacity: 1, clipWindows: [
            .init(start: 0, end: 0.5, position: left), .init(start: 0.5, end: 1, position: right)
        ])
        XCTAssertEqual(source.window(at: 0.4)?.position, left)
        XCTAssertEqual(source.window(at: 0.5)?.position, right)
        XCTAssertNil(source.window(at: 1), "nothing at the last clip's end")
    }

    private func addTrack(_ url: URL, to composition: AVMutableComposition, at time: CMTime) async throws -> CMPersistentTrackID {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let source = try XCTUnwrap(tracks.first)
        let track = try XCTUnwrap(composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid))
        try track.insertTimeRange(CMTimeRange(start: .zero, duration: try await asset.load(.duration)), of: source, at: time)
        return track.trackID
    }

    // Uncompressed frames, no encoder: CI's virtual Macs hang on the hardware H.264 one.
    private func writeMovie(to url: URL, color: CIColor, frames: Int) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: nil)
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        var pixels: CVPixelBuffer?
        CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_32BGRA, nil, &pixels)
        let frame = try XCTUnwrap(pixels)
        CIContext().render(CIImage(color: color).cropped(to: CGRect(x: 0, y: 0, width: 320, height: 180)), to: frame)
        var formatOut: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: frame, formatDescriptionOut: &formatOut)
        let format = try XCTUnwrap(formatOut)
        for index in 0..<frames {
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
