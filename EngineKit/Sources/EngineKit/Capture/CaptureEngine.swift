//
//  CaptureEngine.swift
//  EngineKit
//
//  Created by Ralphy on 2026-01-18.
//

import Foundation
import ScreenCaptureKit
import AVFoundation
import os.log

/// CaptureEngine manages screen and audio recording using ScreenCaptureKit
public actor CaptureEngine {
    let logger = Logger(subsystem: "com.projectstudio.enginekit", category: "CaptureEngine")

    // MARK: - Properties

    /// Shared instance
    public static let shared = CaptureEngine()

    var currentSession: RecordingSession?

    let sourceSelector = SourceSelector.shared
    let permissionManager = PermissionManager.shared
    
    var streamDelegate: StreamDelegate?
    var videoStreamOutput: CaptureStreamOutput?
    var audioStreamOutput: CaptureStreamOutput?
    var frameContinuations: [AsyncStream<SendableSampleBuffer>.Continuation] = []
    
    // Debug counters
    var videoFrameCount = 0
    var audioFrameCount = 0

    var durationTimerTask: Task<Void, Never>?

    // MARK: - Initialization

    private init() {}

    // MARK: - Public API

    /// Start a recording session with the given configuration
    /// - Parameters:
    ///   - config: Capture configuration
    ///   - outputURL: Base URL for output files
    /// - Returns: RecordingSession
    public func startRecording(
        config: CaptureConfiguration,
        outputURL: URL
    ) async throws -> RecordingSession {
        // Check if recording is already in progress
        guard currentSession == nil else {
            throw CaptureError.recordingAlreadyInProgress
        }

        // Check permissions
        let healthCheck = await permissionManager.performHealthCheck()
        guard healthCheck.canRecord(
            needsScreenRecording: true,
            needsMicrophone: false,
            needsCamera: false
        ) else {
            throw CaptureError.permissionDenied
        }

        // Validate configuration
        try validateConfiguration(config)

        // Create session
        let session = RecordingSession()
        currentSession = session

        // Setup capture
        let (streamConfig, filter) = try await setupStreamConfiguration(config)

        // Create asset writers
        // Note: outputURL is already the full path to screen.mov (passed from Recorder.swift)
        // We need to derive the base directory for system_audio.m4a
        let screenVideoURL = outputURL
        let baseDirectory = outputURL.deletingLastPathComponent()
        let systemAudioURL = config.captureSystemAudio ? baseDirectory.appendingPathComponent("system_audio.m4a") : nil

        // streamConfig already has the correct output dimensions (computed in setupStreamConfiguration)
        let (videoWriter, pixelBufferAdaptor) = try await createVideoWriter(
            outputURL: screenVideoURL,
            width: streamConfig.width,
            height: streamConfig.height,
            frameRate: config.frameRate
        )

        guard let videoInput = videoWriter.inputs.first else {
            throw CaptureError.failedToCreateAssetWriter(underlying: NSError(domain: "CaptureEngine", code: -1, userInfo: [NSLocalizedDescriptionKey: "Video writer has no inputs"]))
        }
        session.setVideoWriter(videoWriter, input: videoInput, adaptor: pixelBufferAdaptor)

        if config.captureSystemAudio, let audioURL = systemAudioURL {
            let audioWriter = try await createAudioWriter(outputURL: audioURL)
            guard let audioInput = audioWriter.inputs.first else {
                throw CaptureError.failedToCreateAssetWriter(underlying: NSError(domain: "CaptureEngine", code: -1, userInfo: [NSLocalizedDescriptionKey: "Audio writer has no inputs"]))
            }
            session.setAudioWriter(audioWriter, input: audioInput)
        }

        // Create and start stream
        let stream = try await startStream(configuration: streamConfig, filter: filter)
        session.setStream(stream)

        // Start recording
        session.markStarted(at: Date())
        
        // Reset frame counters
        videoFrameCount = 0
        audioFrameCount = 0
        logger.debug("Frame counters reset")

        // Start timer for duration tracking
        startDurationTimer(for: session)

        return session
    }

    /// Posted when the system stops the capture stream mid-recording (display disconnected,
    /// permission revoked, ...). `userInfo["reason"]` is a user-readable string. The recording is
    /// not finalized here: the owner should call `stopRecording` to keep what was captured.
    public static let streamStoppedNotification = Notification.Name("EngineKit.CaptureEngine.streamStopped")

    func handleStreamStopped(_ error: Error, sessionId: UUID?) {
        // A stop we asked for marks the session stopped first, so only unexpected stops get here;
        // the id keeps a late callback from an older stream from stopping a newer recording.
        guard let session = currentSession, session.isRecording, session.id == sessionId else { return }
        LogError(.capture, "Capture stream stopped unexpectedly: \(error.localizedDescription)")
        Self.postStreamStopped(error)
    }

    static func postStreamStopped(_ error: Error) {
        NotificationCenter.default.post(name: streamStoppedNotification, object: nil,
                                        userInfo: ["reason": error.localizedDescription])
    }

    /// Stop the current recording session
    /// - Parameter session: The session to stop
    /// - Returns: RecordingResult with paths to recorded files
    public func stopRecording(session: RecordingSession) async throws -> RecordingResult {
        guard currentSession?.id == session.id else {
            throw CaptureError.recordingNotStarted
        }

        guard session.isRecording else {
            throw CaptureError.recordingNotStarted
        }

        // Mark as stopped IMMEDIATELY to prevent double calls
        session.markStopped()
        // However this ends (including a failed encoder), release the engine: otherwise the next
        // startRecording throws recordingAlreadyInProgress until the app restarts.
        defer { currentSession = nil }
        durationTimerTask?.cancel()
        durationTimerTask = nil

        logger.debug("Stopping stream...")
        // Stop stream
        if let stream = session.getStream() {
            try? await stream.stopCapture()
        }
        finishFramePumps()
        logger.debug("Stream stopped")

        logger.debug("Finalizing video writer...")
        // Mark inputs as finished BEFORE finalizing writers
        if let videoInput = session.getVideoInput() {
            videoInput.markAsFinished()
        }
        if let audioInput = session.getAudioInput() {
            audioInput.markAsFinished()
        }
        
        // Finalize writers - Check status first to avoid double finalization
        if let videoWriter = session.getVideoWriter(), videoWriter.status == .writing {
            await videoWriter.finishWriting()
            logger.debug("Video writer status: \(videoWriter.status.rawValue)")
            if let error = videoWriter.error {
                let code = (error as NSError).code
                logger.error("Video writer error [code=\(code)]: \(error.localizedDescription)")
                // Track -10877 and other writer errors for diagnostics
                LogWarning(.capture, "Video writer error code \(code): \(error.localizedDescription)")
            }
        } else if let videoWriter = session.getVideoWriter() {
            logger.debug("Video writer already finalized with status: \(videoWriter.status.rawValue)")
        }

        logger.debug("Finalizing audio writer...")
        if let audioWriter = session.getAudioWriter(), audioWriter.status == .writing {
            await audioWriter.finishWriting()
            logger.debug("Audio writer status: \(audioWriter.status.rawValue)")
            if let error = audioWriter.error {
                let code = (error as NSError).code
                logger.error("Audio writer error [code=\(code)]: \(error.localizedDescription)")
                LogWarning(.capture, "Audio writer error code \(code): \(error.localizedDescription)")
            }
        } else if let audioWriter = session.getAudioWriter() {
            logger.debug("Audio writer already finalized with status: \(audioWriter.status.rawValue)")
        }
        
        // If the video encoder failed mid-recording the .mov is unusable (it opens as
        // "Cannot Open" in the editor). Surface it as a failed recording instead of
        // returning a corrupt file as if it succeeded.
        if let videoWriter = session.getVideoWriter(), videoWriter.status == .failed {
            let reason = videoWriter.error?.localizedDescription ?? "video encoder error"
            logger.error("Recording failed — video writer status .failed: \(reason)")
            throw CaptureError.recordingFailed(reason: reason)
        }

        // Print frame statistics
        logger.debug("Total video frames: \(self.videoFrameCount)")
        logger.debug("Total audio frames: \(self.audioFrameCount)")

        // Get output paths from session (these are the real paths where files were created)
        guard let screenVideoPath = session.getVideoOutputURL() else {
            throw CaptureError.recordingNotStarted
        }

        logger.debug("Video output path: \(screenVideoPath.path)")
        
        // Check if file exists
        let fileExists = FileManager.default.fileExists(atPath: screenVideoPath.path)
        logger.debug("Video file exists: \(fileExists)")
        
        if fileExists {
            do {
                let attributes = try FileManager.default.attributesOfItem(atPath: screenVideoPath.path)
                if let fileSize = attributes[.size] as? NSNumber {
                    logger.debug("Video file size: \(fileSize.int64Value) bytes")
                }
            } catch {
                logger.error("Failed to get file attributes: \(error.localizedDescription)")
            }
        }

        let result = RecordingResult(
            screenVideoPath: screenVideoPath,
            systemAudioPath: session.getAudioOutputURL(),
            duration: session.duration,
            startTime: session.startTime ?? Date(),
            endTime: Date(),
            sessionId: session.id,
            sessionIsRecording: session.isRecording
        )

        return result
    }

    /// Pause the current recording session
    public func pauseRecording(session: RecordingSession) async throws {
        guard currentSession?.id == session.id else {
            throw CaptureError.recordingNotStarted
        }

        // Pause stream
        if let stream = session.getStream() {
            try? await stream.stopCapture()
        }
    }

    /// Resume the current recording session
    public func resumeRecording(session: RecordingSession) async throws {
        guard currentSession?.id == session.id else {
            throw CaptureError.recordingNotStarted
        }

        // Resume stream
        // Note: ScreenCaptureKit doesn't support pause/resume directly
        // We would need to stop and restart with proper time offset handling
        throw CaptureError.recordingNotStarted
    }

}
