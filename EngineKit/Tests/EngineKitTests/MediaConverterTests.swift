import AVFoundation
import CoreImage
import XCTest
@testable import EngineKit

final class MediaConverterTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("formats-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func testGarbageIsNotPlayable() async throws {
        let fake = folder.appendingPathComponent("broken.mkv")
        try Data("not a movie".utf8).write(to: fake)
        let playable = await MediaConverter.isPlayable(fake)
        XCTAssertFalse(playable)
    }

    /// terminate() on a process that never launched raised an Objective-C exception and took the app down.
    func testCancellingBeforeTheConverterStartsIsSafe() async {
        let task = Task { await MediaConverter.run(URL(fileURLWithPath: "/bin/sleep"), ["5"]) }
        task.cancel()
        let finished = await task.value
        XCTAssertFalse(finished)
    }

    func testPlayableMovieIsCopiedNotConverted() async throws {
        let movie = folder.appendingPathComponent("clip.mov")
        try await writeMovie(to: movie)
        let project = folder.appendingPathComponent("project")
        let path = try await ProjectLibrary.stageMedia(from: movie, intoProjectDirectory: project)
        XCTAssertEqual(path, "assets/clip.mov")
    }

    /// Needs an ffmpeg that writes Matroska (Homebrew's) to make the fixture; skipped without one.
    func testMatroskaIsConvertedToAPlayableMovie() async throws {
        guard let maker = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"]
            .first(where: FileManager.default.isExecutableFile(atPath:)) else {
            throw XCTSkip("No ffmpeg here to make a Matroska fixture")
        }
        let mkv = folder.appendingPathComponent("clip.mkv")
        let made = await MediaConverter.run(URL(fileURLWithPath: maker), [
            "-f", "lavfi", "-i", "testsrc2=size=320x180:rate=10:duration=1", "-c:v", "mpeg4", "-f", "matroska", mkv.path
        ])
        try XCTSkipUnless(made, "This ffmpeg cannot write Matroska")
        let before = await MediaConverter.isPlayable(mkv)
        XCTAssertFalse(before, "macOS does not open Matroska by itself")

        let project = folder.appendingPathComponent("project")
        let path = try await ProjectLibrary.stageMedia(from: mkv, intoProjectDirectory: project)
        XCTAssertEqual(path, "assets/clip.mov")
        let after = await MediaConverter.isPlayable(project.appendingPathComponent(path))
        XCTAssertTrue(after)
    }

    private func writeMovie(to url: URL) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        // Uncompressed frames, no encoder: CI's virtual Macs hang on the hardware H.264 one.
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: nil)
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        var pixels: CVPixelBuffer?
        CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_32BGRA, nil, &pixels)
        let frame = try XCTUnwrap(pixels)
        CIContext().render(CIImage(color: .blue).cropped(to: CGRect(x: 0, y: 0, width: 320, height: 180)), to: frame)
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
