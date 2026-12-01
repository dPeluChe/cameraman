import AVFoundation
import XCTest
@testable import EngineKit

final class VoiceIsolationTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("voice-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("sources"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func makeProject(mic: Bool) -> Project {
        let sources = Project.Sources(
            syncReference: "screen",
            screen: Project.Sources.MediaTrack(path: "sources/screen.mov", fps: 60, size: Project.Sources.Size(w: 1920, h: 1080),
                                               syncOffsetMs: 0, sha256: "", sizeBytes: 1),
            camera: nil,
            audio: mic ? Project.Sources.AudioTracks(mic: .init(path: "sources/ABC_mic_audio.m4a")) : nil,
            telemetry: nil
        )
        let canvas = Project.Canvas(
            format: Project.Canvas.Format(aspect: "16:9", w: 1920, h: 1080),
            background: Project.Canvas.Background(type: "solid", value: "#000000", fitMode: nil),
            layout: Project.Canvas.Layout(type: "pip", camera: nil)
        )
        let timeline = Project.Timeline(duration: 10, segments: [
            Project.Timeline.Segment(id: "s", sourceIn: 0, sourceOut: 10, timelineIn: 0, speed: 1)
        ])
        return Project(projectId: UUID(), name: "Voice", sources: sources, timeline: timeline, canvas: canvas)
    }

    func testOldProjectsDecodeWithIsolationOff() throws {
        let project = makeProject(mic: true)
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(project)) as? [String: Any] ?? [:]
        json.removeValue(forKey: "micVoiceIsolation")
        let decoded = try JSONDecoder().decode(Project.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertFalse(decoded.micVoiceIsolation)
    }

    func testMicPathFollowsTheSwitchAndTheCleanCopy() throws {
        var project = makeProject(mic: true)
        XCTAssertEqual(VoiceIsolation.micPath(for: project, in: folder), "sources/ABC_mic_audio.m4a")

        project.micVoiceIsolation = true
        // Asked for, but the clean copy is not made yet: the original keeps playing.
        XCTAssertEqual(VoiceIsolation.micPath(for: project, in: folder), "sources/ABC_mic_audio.m4a")

        let clean = VoiceIsolation.cleanPath(for: "sources/ABC_mic_audio.m4a")
        XCTAssertEqual(clean, "cache/voice/ABC_mic_audio-isolated-v1.m4a")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("cache/voice"), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: folder.appendingPathComponent(clean).path, contents: Data([0]))
        XCTAssertEqual(VoiceIsolation.micPath(for: project, in: folder), clean)

        XCTAssertNil(VoiceIsolation.micPath(for: makeProject(mic: false), in: folder))
    }

    func testSwitchNeedsAMic() async {
        let withoutMic = EditorModel(project: makeProject(mic: false))
        if case .success = await withoutMic.setMicVoiceIsolation(true) { XCTFail("no mic, nothing to isolate") }

        let withMic = EditorModel(project: makeProject(mic: true))
        let result = await withMic.setMicVoiceIsolation(true)
        XCTAssertEqual(result.getProject()?.micVoiceIsolation, true)
    }

    /// Runs the real unit; skipped where macOS does not offer it.
    func testRenderKeepsLengthAndTiming() async throws {
        var description = AudioComponentDescription(
            componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_AUSoundIsolation,
            componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
        guard AudioComponentFindNext(nil, &description) != nil else { throw XCTSkip("AUSoundIsolation is not available here") }

        // Bursts of a harmonic tone, a rough stand-in for syllables, in noise.
        let source = folder.appendingPathComponent("sources/ABC_mic_audio.caf")
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
        let file = try AVAudioFile(forWriting: source, settings: format.settings)
        let frames = 48_000 * 4
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
        buffer.frameLength = AVAudioFrameCount(frames)
        var seed: UInt32 = 7
        for i in 0..<frames {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let noise = (Float(seed >> 8) / Float(1 << 24) - 0.5) * 0.02
            let t = Float(i) / 48_000
            let voiced: Float = (i / 9_600) % 2 == 0 ? 0.3 * (sin(2 * .pi * 180 * t) + 0.5 * sin(2 * .pi * 360 * t)) : 0
            buffer.floatChannelData![0][i] = voiced + noise
        }
        try file.write(from: buffer)

        let output = folder.appendingPathComponent("clean.m4a")
        try await VoiceIsolation.render(source, to: output)
        let clean = try AVAudioFile(forReading: output)
        XCTAssertEqual(Double(clean.length), Double(frames), accuracy: 2_048, "the clean copy is as long as the source")
        let lag = try VoiceIsolation.measureLag(original: source, processed: output)
        XCTAssertLessThanOrEqual(lag, 48 * 5, "the clean copy is in time with the source (under 5 ms)")
    }
}
