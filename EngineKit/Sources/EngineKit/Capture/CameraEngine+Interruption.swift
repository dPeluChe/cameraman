//
//  CameraEngine+Interruption.swift
//  EngineKit
//
//  Closes the camera track in order when the camera disconnects or the capture session fails
//  (issue #154). The screen recording is not touched.
//

import Foundation
import AVFoundation

extension CameraEngine {
    /// Posted once per recording when the camera stops by itself (unplugged, Continuity Camera lost,
    /// session runtime error). `userInfo["reason"]` is a user-readable string and `userInfo["kind"]`
    /// is `CameraInterruption.Kind.rawValue`. What the camera recorded up to then is kept when valid;
    /// the screen recording keeps going.
    public static let cameraInterruptedNotification = Notification.Name("EngineKit.CameraEngine.cameraInterrupted")

    static func postInterruption(_ interruption: CameraInterruption, center: NotificationCenter = .default) {
        center.post(name: cameraInterruptedNotification, object: nil,
                    userInfo: ["reason": interruption.reason, "kind": interruption.kind.rawValue])
    }

    func installInterruptionMonitor(deviceID: String, captureSession: AVCaptureSession, session: RecordingSession) {
        let sessionID = session.id
        let monitor = CameraInterruptionMonitor(deviceID: deviceID) { [weak self] interruption in
            Task { await self?.handleInterruption(interruption, sessionID: sessionID) }
        }
        monitor.start(session: captureSession)
        interruptionMonitor = monitor
    }

    func removeInterruptionMonitor() {
        interruptionMonitor?.stop()
        interruptionMonitor = nil
    }

    func handleInterruption(_ interruption: CameraInterruption, sessionID: UUID) async {
        guard let session = currentSession, session.id == sessionID, session.isRecording,
              session.interruption == nil else { return }
        session.setInterruption(interruption)
        session.markStopped()
        durationTimerTask?.cancel()
        durationTimerTask = nil
        LogError(.capture, "Camera interrupted: \(interruption.reason)")
        // A user stop that arrives while the writer is closing waits on this task.
        let closing = Task { await self.closeWriter(session: session) }
        interruptionCloseTask = closing
        await closing.value
        Self.postInterruption(interruption)
    }

    /// Stops the capture session and finalizes the writer, recording any failure in the session's health.
    func closeWriter(session: RecordingSession) async {
        session.getCaptureSession()?.stopRunning()
        session.getAssetWriterInput()?.markAsFinished()
        let health = session.getWriterHealth()
        if let writer = session.getAssetWriter() {
            if writer.status == .writing { await writer.finishWriting() }
            // The writer must end `.completed` with a non-empty file, otherwise the track is unusable.
            health.evaluateFinish(status: writer.status, error: writer.error, fileURL: session.getOutputURL())
        } else {
            health.markFailed("Camera writer was never created")
        }
    }

    /// Builds the result of an already-closed session; removes the file when it is unusable.
    static func makeResult(session: RecordingSession, config: CameraConfiguration) throws -> RecordingResult {
        guard let outputURL = session.getOutputURL() else { throw CameraError.recordingNotStarted }
        let failureReason = session.getWriterHealth().failureReason
        if failureReason != nil {
            // Never hand back a broken camera.mov: the screen track must still be saved without it.
            try? FileManager.default.removeItem(at: outputURL)
        }
        return RecordingResult(
            session: session,
            cameraVideoPath: failureReason == nil ? outputURL : nil,
            duration: session.duration,
            syncOffsetMs: config.syncOffsetMs,
            startTime: session.startTime ?? Date(),
            endTime: Date(),
            failureReason: failureReason,
            interruption: session.interruption
        )
    }
}
