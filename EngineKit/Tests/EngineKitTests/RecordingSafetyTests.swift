import AVFoundation
import XCTest
@testable import EngineKit

final class RecordingSafetyTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("RecordingSafety-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func buffer(_ value: Float) throws -> AVAudioPCMBuffer {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 512))
        buffer.frameLength = 512
        for channel in 0..<2 { for index in 0..<512 { buffer.floatChannelData![channel][index] = 0 } }
        buffer.floatChannelData![1][300] = value
        return buffer
    }

    func testDeadInputIsReportedAfterAFewSeconds() throws {
        let start = Date()
        let monitor = MicSignalMonitor(startedAt: start)
        monitor.observe(try buffer(0), at: start.addingTimeInterval(3))
        XCTAssertFalse(monitor.isSilent(at: start.addingTimeInterval(3)))
        XCTAssertTrue(monitor.isSilent(at: start.addingTimeInterval(5)))
    }

    func testRoomNoiseCountsAsSoundAndAPauseBetweenSentencesDoesNotWarn() throws {
        let start = Date()
        let monitor = MicSignalMonitor(startedAt: start)
        monitor.observe(try buffer(0.0002), at: start.addingTimeInterval(1))
        XCTAssertFalse(monitor.isSilent(at: start.addingTimeInterval(20)))
        XCTAssertTrue(monitor.isSilent(at: start.addingTimeInterval(32)))
        monitor.observe(try buffer(0.1), at: start.addingTimeInterval(33))
        XCTAssertFalse(monitor.isSilent(at: start.addingTimeInterval(34)))
    }

    func testPauseNeverWarnsAndResumeRestartsTheWait() {
        let start = Date()
        let monitor = MicSignalMonitor(startedAt: start)
        monitor.suspend()
        XCTAssertFalse(monitor.isSilent(at: start.addingTimeInterval(59)))
        monitor.restart(at: start.addingTimeInterval(60))
        XCTAssertFalse(monitor.isSilent(at: start.addingTimeInterval(62)))
    }

    func testOnlyEmptyRecordingFoldersAreRemoved() throws {
        let fm = FileManager.default
        let empty = directory.appendingPathComponent("recording_empty/telemetry")
        let full = directory.appendingPathComponent("recording_full/telemetry")
        let other = directory.appendingPathComponent("notes")
        for folder in [empty, full, other] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        try Data("x".utf8).write(to: full.appendingPathComponent("cursor.jsonl"))
        try Data().write(to: empty.appendingPathComponent(".DS_Store"))

        RecordingFolders.removeEmpty(in: directory)

        XCTAssertFalse(fm.fileExists(atPath: empty.deletingLastPathComponent().path))
        XCTAssertTrue(fm.fileExists(atPath: full.appendingPathComponent("cursor.jsonl").path))
        XCTAssertTrue(fm.fileExists(atPath: other.path))
    }

    func testDeletedProjectGoesToTheTrash() async throws {
        let store = ProjectStore(baseDirectory: directory)
        let id = UUID()
        let folder = directory.appendingPathComponent(id.uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("video".utf8).write(to: folder.appendingPathComponent("screen.mov"))

        let trashed = try await store.trashProject(projectId: id)
        let location = try XCTUnwrap(trashed)
        defer { try? FileManager.default.removeItem(at: location) }

        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: location.appendingPathComponent("screen.mov").path))
    }

    func testStoppedTelemetryEndsItsSession() async throws {
        let recorder = TelemetryRecorder()
        _ = try await recorder.startRecording(config: .init(outputDirectory: directory, referenceStart: Date()))
        let session = Recorder.RecordingSession()
        session.telemetryRecorder = recorder
        await session.stopTelemetry()
        let isRecording = await recorder.isRecording()
        XCTAssertFalse(isRecording)
    }
}
