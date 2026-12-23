import AVFoundation
import XCTest
@testable import EngineKit

@MainActor
final class MusicRendererTests: XCTestCase {
    private func tempURL() -> URL { MotionTestSupport.tempURL("music.m4a") }

    private func samples(of url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let channel = try XCTUnwrap(buffer.floatChannelData)[0]
        return Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
    }

    func testEveryStyleRendersItsExactLengthWithSound() async throws {
        for style in MusicStyle.allCases {
            let url = tempURL()
            defer { try? FileManager.default.removeItem(at: url) }
            let seconds = try await MusicRenderer.render(MusicSource(score: .style(style), options: MusicRenderOptions(duration: 6)), to: url)
            XCTAssertEqual(seconds, 6, accuracy: 0.001, style.rawValue)
            let track = try await AVURLAsset(url: url).load(.duration).seconds
            XCTAssertEqual(track, 6, accuracy: 0.1, style.rawValue)
            let peak = try samples(of: url).map(abs).max() ?? 0
            XCTAssertGreaterThan(peak, 0.1, "\(style.rawValue) must be audible")
            XCTAssertLessThan(peak, 1, "\(style.rawValue) must not clip")
        }
    }

    func testTheSameSeedGivesTheSameMusicAndAnotherDoesNot() async throws {
        let urls = (0..<3).map { _ in tempURL() }
        defer { urls.forEach { try? FileManager.default.removeItem(at: $0) } }
        let seeds = [7, 7, 8]
        for (url, seed) in zip(urls, seeds) {
            try await MusicRenderer.render(MusicSource(score: .style(.acoustic), options: MusicRenderOptions(duration: 3, seed: seed)), to: url)
        }
        let (first, same, other) = (try samples(of: urls[0]), try samples(of: urls[1]), try samples(of: urls[2]))
        let difference = { (a: [Float], b: [Float]) in zip(a, b).map { abs($0 - $1) }.max() ?? 1 }
        // Renders of a seed differ by up to -54 dB from run to run: inaudible, but never assert equality.
        XCTAssertLessThan(difference(first, same), 0.005)
        XCTAssertGreaterThan(difference(first, other), 0.01)
    }

    func testVoicesOutliveTheSchedulingWindows() async throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let score = "m.pluck('A3', 9.5, { vel: 1 });"
        try await MusicRenderer.render(MusicSource(score: .code(score), options: MusicRenderOptions(duration: 12)), to: url)
        let audio = try samples(of: url)
        XCTAssertEqual(audio[..<(48_000 * 9)].map(abs).max() ?? 1, 0, accuracy: 0.001, "nothing before the note")
        XCTAssertGreaterThan(audio[(48_000 * 9 + 24_000)...].map(abs).max() ?? 0, 0.1, "a note in a later window must play")
    }

    /// A style renders in segments; the same score as code renders in one pass. Both must be the same music.
    func testLofiSegmentsJoinWithoutASeam() async throws { try await checkSeams(.lofi) }
    /// These two hold the longest notes, so they are the ones a short lead-in would cut.
    func testAmbientSegmentsJoinWithoutASeam() async throws { try await checkSeams(.ambient) }
    func testCinematicSegmentsJoinWithoutASeam() async throws { try await checkSeams(.cinematic) }

    private func checkSeams(_ style: MusicStyle) async throws {
        let options = MusicRenderOptions(duration: 92, seed: 3)
        let urls = [tempURL(), tempURL()]
        defer { urls.forEach { try? FileManager.default.removeItem(at: $0) } }
        try await MusicRenderer.render(MusicSource(score: .style(style), options: options), to: urls[0])
        try await MusicRenderer.render(MusicSource(score: .code("Score.styles.\(style.rawValue)(m, options);"), options: options), to: urls[1])
        let (joined, whole) = (try samples(of: urls[0]), try samples(of: urls[1]))
        XCTAssertEqual(joined.count, whole.count)

        func difference(from start: Double, to end: Double) -> Float {
            let range = Int(start * 48_000)..<Int(end * 48_000)
            let gap = range.reduce(Float(0)) { $0 + pow(joined[$1] - whole[$1], 2) }
            return (gap / range.reduce(Float(0)) { $0 + pow(whole[$1], 2) }).squareRoot()
        }
        // Halves meet at 44 or 48 s. What differs is vinyl and drum noise, which is random anyway.
        for start in [20.0, 43.5, 47.5, 60] {
            let gap = difference(from: start, to: start + 1)
            XCTAssertLessThan(gap, 0.25, "at \(start) s")
        }
    }

    func testAPluckedStringIsInTune() async throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        try await MusicRenderer.render(MusicSource(score: .code("m.pluck('G5', 0.2, { vel: 1 });"), options: MusicRenderOptions(duration: 2)), to: url)
        let audio = try samples(of: url)[24_000..<62_400].map(Double.init)
        func strength(_ cents: Int) -> Double {
            let step = 2 * Double.pi * 440 * pow(2, (79 - 69 + Double(cents) / 100) / 12) / 48_000
            var (real, imaginary) = (0.0, 0.0)
            for (i, sample) in audio.enumerated() {
                let window = sin(.pi * Double(i) / Double(audio.count))
                real += sample * window * cos(step * Double(i))
                imaginary += sample * window * sin(step * Double(i))
            }
            return real * real + imaginary * imaginary
        }
        let best = try XCTUnwrap(stride(from: -40, through: 40, by: 2).max { strength($0) < strength($1) })
        XCTAssertLessThanOrEqual(abs(best), 4, "cents away from G5")
    }

    func testASampleIsRenderedOnceAndKept() async throws {
        let file = try await MusicRenderer.sample(of: .tech)
        let track = try await AVURLAsset(url: file).load(.duration).seconds
        XCTAssertEqual(track, MusicRenderer.sampleDuration, accuracy: 0.1)
        let modified = try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
        let again = try await MusicRenderer.sample(of: .tech)
        XCTAssertEqual(again, file)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date, modified)
    }

    func testAnImportedSongIsCopiedAndCutAndAFileWithoutAudioLeavesNothing() async throws {
        let song = tempURL(), directory = MotionTestSupport.tempURL("project")
        defer { [song, directory].forEach { try? FileManager.default.removeItem(at: $0) } }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try await MusicRenderer.render(MusicSource(score: .style(.lofi), options: MusicRenderOptions(duration: 4)), to: song)

        let cut = try await RenderedMusic.importSong(from: song, into: directory, upTo: 2.5)
        XCTAssertEqual(cut.seconds, 2.5)
        XCTAssertTrue(FileManager.default.fileExists(atPath: cut.file.path))
        XCTAssertEqual(cut.path, "assets/\(cut.file.lastPathComponent)")
        let whole = try await RenderedMusic.importSong(from: song, into: directory, upTo: nil)
        XCTAssertEqual(whole.seconds, 4, accuracy: 0.1)

        let text = directory.appendingPathComponent("notes.txt")
        try Data("not audio".utf8).write(to: text)
        let before = try FileManager.default.contentsOfDirectory(atPath: directory.appendingPathComponent("assets").path)
        do {
            _ = try await RenderedMusic.importSong(from: text, into: directory, upTo: nil)
            XCTFail("A file without audio must be refused")
        } catch {}
        let after = try FileManager.default.contentsOfDirectory(atPath: directory.appendingPathComponent("assets").path)
        XCTAssertEqual(Set(after), Set(before))
    }

    func testScoreErrorsReachTheCaller() async {
        let url = tempURL()
        for (score, expected) in [("m.nope();", "nope"), ("", "no sound"), ("m.key('H minor');", "Unknown key")] {
            do {
                try await MusicRenderer.render(MusicSource(score: .code(score), options: MusicRenderOptions(duration: 2)), to: url)
                XCTFail("'\(score)' should fail")
            } catch {
                XCTAssertTrue(error.localizedDescription.contains(expected), error.localizedDescription)
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        }
    }

    func testOptionsAreChecked() {
        let invalid = [
            MusicRenderOptions(duration: 601), MusicRenderOptions(duration: 10, bpm: 500),
            MusicRenderOptions(duration: 10, intensity: 2),
        ]
        for options in invalid {
            XCTAssertThrowsError(try MusicRenderer.validate(MusicSource(score: .style(.ambient), options: options)))
        }
    }

    func testASourceSurvivesItsSidecar() throws {
        let url = tempURL()
        let source = MusicSource(score: .code("m.bell('A4', 0);"), options: MusicRenderOptions(duration: 5, seed: 4, key: "D dorian"))
        defer { RenderedAssets.remove(url) }
        try source.save(for: url)
        XCTAssertEqual(MusicSource.load(for: url), source)
    }

    func testRenderedNamesAreExact() {
        XCTAssertTrue(RenderedAssets.isRendered(RenderedAssets.newFileName(.music), as: .music))
        XCTAssertFalse(RenderedAssets.isRendered("music-intro.m4a", as: .music))
        XCTAssertFalse(RenderedAssets.isRendered(RenderedAssets.newFileName(.motion), as: .music))
    }
}
