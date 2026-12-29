//
//  CameraWriterFailureTests.swift
//  EngineKitTests
//
//  Camera AVAssetWriter failure detection (issue #153). No hardware needed.
//

import XCTest
@testable import EngineKit
import AVFoundation

@available(macOS 13.0, *)
final class CameraWriterFailureTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CameraWriterFailureTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    private let writeError = NSError(domain: "test", code: 42, userInfo: [NSLocalizedDescriptionKey: "disk full"])

    // MARK: - During recording

    func testHealthyWriterIsNotFailed() {
        let health = CameraWriterHealth()
        XCTAssertTrue(health.observe(status: .writing, error: nil))
        XCTAssertFalse(health.hasFailed)
        XCTAssertNil(health.failureReason)
    }

    func testAppendFailureMarksFailureAndKeepsError() {
        let health = CameraWriterHealth()
        health.noteAppendFailed(status: .failed, error: writeError)
        XCTAssertTrue(health.hasFailed)
        XCTAssertTrue(health.failureReason?.contains("disk full") == true)
    }

    func testFailedWriterStatusMarksFailure() {
        let health = CameraWriterHealth()
        XCTAssertFalse(health.observe(status: .failed, error: writeError))
        XCTAssertTrue(health.hasFailed)
        XCTAssertTrue(health.failureReason?.contains("disk full") == true)
    }

    func testNonWritingStatusMarksFailure() {
        let health = CameraWriterHealth()
        XCTAssertFalse(health.observe(status: .cancelled, error: nil))
        XCTAssertTrue(health.hasFailed)
    }

    func testFirstFailureReasonIsKept() {
        let health = CameraWriterHealth()
        health.markFailed("first")
        health.markFailed("second")
        XCTAssertEqual(health.failureReason, "first")
        XCTAssertFalse(health.observe(status: .writing, error: nil), "A failed track stays failed")
    }

    func testRealWriterToMissingDirectoryFailsAndIsDetected() throws {
        // The parent directory is never created, so startWriting() fails deterministically
        // (a writer with no inputs may start fine on macOS 15).
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("nonexistent-\(UUID().uuidString)")
            .appendingPathComponent("camera.mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        XCTAssertFalse(writer.startWriting(), "A writer to a missing directory cannot start")
        XCTAssertEqual(writer.status, .failed)
        XCTAssertNotNil(writer.error)
        let health = CameraWriterHealth()
        XCTAssertFalse(health.observe(status: writer.status, error: writer.error))
        XCTAssertTrue(health.hasFailed)
        XCTAssertNotNil(health.failureReason)
    }

    // MARK: - After finishWriting

    func testFinishWithNonCompletedStatusFails() {
        let url = tempDir.appendingPathComponent("camera.mov")
        FileManager.default.createFile(atPath: url.path, contents: Data([1, 2, 3]))
        let health = CameraWriterHealth()
        let reason = health.evaluateFinish(status: .failed, error: writeError, fileURL: url)
        XCTAssertNotNil(reason)
    }

    func testFinishCompletedWithEmptyFileFails() {
        let url = tempDir.appendingPathComponent("camera.mov")
        FileManager.default.createFile(atPath: url.path, contents: Data())
        XCTAssertNotNil(CameraWriterHealth().evaluateFinish(status: .completed, error: nil, fileURL: url))
    }

    func testFinishCompletedWithMissingFileFails() {
        let url = tempDir.appendingPathComponent("missing.mov")
        XCTAssertNotNil(CameraWriterHealth().evaluateFinish(status: .completed, error: nil, fileURL: url))
    }

    func testFinishCompletedWithFileSucceeds() {
        let url = tempDir.appendingPathComponent("camera.mov")
        FileManager.default.createFile(atPath: url.path, contents: Data([1, 2, 3]))
        XCTAssertNil(CameraWriterHealth().evaluateFinish(status: .completed, error: nil, fileURL: url))
    }

    func testFinishAfterMidRecordingFailureStillFailsEvenIfCompleted() {
        let url = tempDir.appendingPathComponent("camera.mov")
        FileManager.default.createFile(atPath: url.path, contents: Data([1]))
        let health = CameraWriterHealth()
        health.noteAppendFailed(status: .writing, error: nil)
        XCTAssertNotNil(health.evaluateFinish(status: .completed, error: nil, fileURL: url))
    }

    // MARK: - Recorder result

    private func cameraResult(path: URL?, reason: String?) -> CameraEngine.RecordingResult {
        CameraEngine.RecordingResult(
            session: CameraEngine.RecordingSession(),
            cameraVideoPath: path,
            duration: 5,
            syncOffsetMs: 0,
            startTime: Date(),
            endTime: Date(),
            failureReason: reason
        )
    }

    func testRecorderDropsFailedCameraTrackAndExposesWarning() {
        let failed = cameraResult(path: nil, reason: "writer failed")
        let track = Recorder.cameraTrack(from: failed)
        XCTAssertNil(track.path)
        XCTAssertEqual(track.warning, "writer failed")
    }

    func testRecorderDropsCameraPathEvenIfFailureReasonHasPath() {
        let stale = cameraResult(path: URL(fileURLWithPath: "/tmp/camera.mov"), reason: "bad")
        XCTAssertNil(Recorder.cameraTrack(from: stale).path)
    }

    func testRecorderKeepsHealthyCameraTrack() {
        let path = URL(fileURLWithPath: "/tmp/camera.mov")
        let track = Recorder.cameraTrack(from: cameraResult(path: path, reason: nil))
        XCTAssertEqual(track.path, path)
        XCTAssertNil(track.warning)
    }

    func testRecorderWithoutCameraHasNoWarning() {
        let track = Recorder.cameraTrack(from: nil)
        XCTAssertNil(track.path)
        XCTAssertNil(track.warning)
    }

    func testRecordingResultKeepsScreenWhenCameraFailed() {
        let screen = URL(fileURLWithPath: "/tmp/screen.mov")
        let track = Recorder.cameraTrack(from: cameraResult(path: nil, reason: "writer failed"))
        let result = Recorder.RecordingResult(
            session: Recorder.RecordingSession(),
            screenVideoPath: screen,
            systemAudioPath: nil,
            cameraVideoPath: track.path,
            micAudioPath: nil,
            telemetryPath: nil,
            duration: 5,
            syncMetadata: Recorder.SyncMetadata(
                cameraSyncOffsetMs: 0, micAudioSyncOffsetMs: 0,
                systemAudioSyncOffsetMs: 0, syncReference: "screen"
            ),
            startTime: Date(),
            endTime: Date(),
            cameraWarning: track.warning
        )
        XCTAssertEqual(result.screenVideoPath, screen)
        XCTAssertNil(result.cameraVideoPath)
        XCTAssertEqual(result.cameraWarning, "writer failed")
    }
}
