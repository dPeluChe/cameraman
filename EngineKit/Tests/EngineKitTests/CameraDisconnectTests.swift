//
//  CameraDisconnectTests.swift
//  EngineKitTests
//
//  Camera disconnect / runtime error mid-recording (issue #154). No hardware needed: the monitor
//  takes its own NotificationCenter and the engine is driven with a hand-built session.
//

import XCTest
@testable import EngineKit
import AVFoundation
import CoreMedia
import os

extension CameraEngine {
    /// Test hook: make `session` the engine's active session without opening a camera.
    func adopt(_ session: RecordingSession) { currentSession = session }
}

@available(macOS 13.0, *)
final class CameraDisconnectTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CameraDisconnectTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    // MARK: - Helpers

    private final class Collector: Sendable {
        private let items = OSAllocatedUnfairLock(initialState: [CameraInterruption]())
        func add(_ i: CameraInterruption) { items.withLock { $0.append(i) } }
        var all: [CameraInterruption] { items.withLock { $0 } }
    }

    private func makeMonitor(
        deviceID: String = "cam-A",
        center: NotificationCenter,
        into collector: Collector
    ) -> CameraInterruptionMonitor {
        CameraInterruptionMonitor(deviceID: deviceID, center: center) { collector.add($0) }
    }

    /// A session whose writer holds one real frame, so the file is playable once finished.
    private func makeSessionWithFrame(name: String) throws -> CameraEngine.RecordingSession {
        let url = tempDir.appendingPathComponent(name)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 240
        ])
        input.expectsMediaDataInRealTime = true
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)

        var pixelBuffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 320, 240, kCVPixelFormatType_32BGRA, nil, &pixelBuffer)
        let buffer = try XCTUnwrap(pixelBuffer)
        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: buffer, formatDescriptionOut: &format)
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30),
                                        presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(
            allocator: nil, imageBuffer: buffer, formatDescription: try XCTUnwrap(format),
            sampleTiming: &timing, sampleBufferOut: &sample
        )
        XCTAssertTrue(input.append(try XCTUnwrap(sample)))

        let session = CameraEngine.RecordingSession()
        session.setAssetWriter(writer, input: input)
        session.setOutputURL(url)
        session.markStarted(at: Date())
        return session
    }

    // MARK: - Detection

    func testRuntimeErrorFiresInterruptionWithReason() {
        let center = NotificationCenter()
        let collector = Collector()
        let monitor = makeMonitor(center: center, into: collector)
        let capture = AVCaptureSession()
        monitor.start(session: capture)

        let error = NSError(domain: AVFoundationErrorDomain, code: -11819,
                            userInfo: [NSLocalizedDescriptionKey: "Cannot Complete Action"])
        center.post(name: AVCaptureSession.runtimeErrorNotification, object: capture,
                    userInfo: [AVCaptureSessionErrorKey: error])

        XCTAssertEqual(collector.all.count, 1)
        XCTAssertEqual(collector.all.first?.kind, .runtimeError)
        XCTAssertTrue(collector.all.first?.reason.contains("Cannot Complete Action") ?? false)
        monitor.stop()
    }

    func testRuntimeErrorFromAnotherSessionIsIgnored() {
        let center = NotificationCenter()
        let collector = Collector()
        let monitor = makeMonitor(center: center, into: collector)
        // Both sessions must stay alive for the whole test: NotificationCenter does not retain the
        // observed `object`, so a temporary session could be freed and its address reused by the
        // "other" session, making the filter match by accident.
        let monitored = AVCaptureSession()
        let other = AVCaptureSession()
        monitor.start(session: monitored)

        center.post(name: AVCaptureSession.runtimeErrorNotification, object: other, userInfo: nil)

        XCTAssertTrue(collector.all.isEmpty)
        withExtendedLifetime((monitored, other)) { monitor.stop() }
    }

    func testDisconnectOfActiveDeviceFires() {
        let collector = Collector()
        let monitor = makeMonitor(deviceID: "cam-A", center: NotificationCenter(), into: collector)

        monitor.handleDisconnect(uniqueID: "cam-A")

        XCTAssertEqual(collector.all.map(\.kind), [.disconnected])
        XCTAssertTrue(monitor.hasFired)
    }

    func testDisconnectOfAnotherDeviceIsIgnored() {
        let center = NotificationCenter()
        let collector = Collector()
        let monitor = makeMonitor(deviceID: "cam-A", center: center, into: collector)
        let capture = AVCaptureSession()
        monitor.start(session: capture)

        monitor.handleDisconnect(uniqueID: "cam-B")
        monitor.handleDisconnect(uniqueID: nil)
        // A notification whose object is not a device (no unique ID) must not match either.
        center.post(name: AVCaptureDevice.wasDisconnectedNotification, object: nil)

        XCTAssertTrue(collector.all.isEmpty)
        XCTAssertFalse(monitor.hasFired)
        withExtendedLifetime(capture) { monitor.stop() }
    }

    func testRepeatedEventsFireOnce() {
        let collector = Collector()
        let monitor = makeMonitor(center: NotificationCenter(), into: collector)

        monitor.handleRuntimeError(nil)
        monitor.handleDisconnect(uniqueID: "cam-A")
        monitor.handleRuntimeError(nil)

        XCTAssertEqual(collector.all.count, 1)
        XCTAssertEqual(collector.all.first?.kind, .runtimeError)
    }

    func testStopRemovesObservers() {
        let center = NotificationCenter()
        let collector = Collector()
        let monitor = makeMonitor(center: center, into: collector)
        let capture = AVCaptureSession()
        monitor.start(session: capture)
        monitor.stop()
        monitor.stop() // idempotent

        center.post(name: AVCaptureSession.runtimeErrorNotification, object: capture, userInfo: nil)

        XCTAssertTrue(collector.all.isEmpty)
    }

    // MARK: - Engine behavior

    func testInterruptionPublishesNotificationOnce() async throws {
        let engine = CameraEngine()
        let session = try makeSessionWithFrame(name: "once.mov")
        await engine.adopt(session)

        let posted = OSAllocatedUnfairLock(initialState: [String]())
        let observer = NotificationCenter.default.addObserver(
            forName: CameraEngine.cameraInterruptedNotification, object: nil, queue: nil
        ) { note in
            posted.withLock { $0.append(note.userInfo?["reason"] as? String ?? "") }
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        let interruption = CameraInterruption(kind: .disconnected, reason: "The camera was disconnected")
        await engine.handleInterruption(interruption, sessionID: session.id)
        await engine.handleInterruption(interruption, sessionID: session.id)
        await engine.handleInterruption(interruption, sessionID: UUID())

        XCTAssertEqual(posted.withLock { $0 }, ["The camera was disconnected"])
        XCTAssertEqual(session.interruption, interruption)
        XCTAssertFalse(session.isRecording)
    }

    func testStopAfterInterruptionKeepsValidRecording() async throws {
        let engine = CameraEngine()
        let session = try makeSessionWithFrame(name: "kept.mov")
        await engine.adopt(session)
        let interruption = CameraInterruption(kind: .runtimeError, reason: "The camera failed (boom)")

        await engine.handleInterruption(interruption, sessionID: session.id)
        let result = try await engine.stopRecording(session: session, config: .init())

        XCTAssertEqual(result.interruption, interruption)
        XCTAssertNil(result.failureReason)
        let path = try XCTUnwrap(result.cameraVideoPath)
        XCTAssertTrue(FileManager.default.fileExists(atPath: path.path))
        // The engine is free for the next recording.
        let again = CameraEngine.RecordingSession()
        await engine.adopt(again)
        let current = await engine.currentSession?.id
        XCTAssertEqual(current, again.id)
    }

    func testStopAfterInterruptionWithoutUsableFileReportsFailure() async throws {
        let engine = CameraEngine()
        let session = CameraEngine.RecordingSession()
        let url = tempDir.appendingPathComponent("broken.mov")
        FileManager.default.createFile(atPath: url.path, contents: Data())
        session.setOutputURL(url) // no writer: the track cannot be usable
        session.markStarted(at: Date())
        await engine.adopt(session)
        let interruption = CameraInterruption(kind: .disconnected, reason: "The camera was disconnected")

        await engine.handleInterruption(interruption, sessionID: session.id)
        let result = try await engine.stopRecording(session: session, config: .init())

        XCTAssertNil(result.cameraVideoPath)
        XCTAssertNotNil(result.failureReason)
        XCTAssertEqual(result.interruption, interruption)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testUserStopWithoutInterruptionStillWorks() async throws {
        let engine = CameraEngine()
        let session = try makeSessionWithFrame(name: "normal.mov")
        await engine.adopt(session)

        let result = try await engine.stopRecording(session: session, config: .init())

        XCTAssertNil(result.interruption)
        XCTAssertNil(result.failureReason)
        XCTAssertNotNil(result.cameraVideoPath)
    }

    func testInterruptionAfterUserStopIsIgnored() async throws {
        let engine = CameraEngine()
        let session = try makeSessionWithFrame(name: "late.mov")
        await engine.adopt(session)
        _ = try await engine.stopRecording(session: session, config: .init())

        await engine.handleInterruption(
            CameraInterruption(kind: .disconnected, reason: "late"), sessionID: session.id)

        XCTAssertNil(session.interruption)
    }
}
