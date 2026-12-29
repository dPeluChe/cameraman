//
//  CameraEngine.swift
//  EngineKit
//
//  Created by Ralphy on 2026-01-19.
//

import Foundation
import AVFoundation
import os.log

/// CameraEngine manages camera capture as a separate track
public actor CameraEngine {
    // MARK: - Properties

    /// Shared instance
    public static let shared = CameraEngine()

    var currentSession: RecordingSession?
    var durationTimerTask: Task<Void, Never>?
    var interruptionMonitor: CameraInterruptionMonitor?
    var interruptionCloseTask: Task<Void, Never>?
    private let permissionManager = PermissionManager.shared

    // MARK: - Initialization

    // Internal so tests can build isolated engines; production code uses `shared`.
    init() {}

    // MARK: - Public API

    /// List all available camera devices
    /// - Returns: Array of CameraDevice
    public func listAvailableCameras() -> [CameraDevice] {
        var types: [AVCaptureDevice.DeviceType] = [.builtInWideAngleCamera]
        if #available(macOS 14.0, *) { types += [.external, .continuityCamera] } else { types.append(.externalUnknown) }
        if #available(macOS 13.0, *) { types.append(.deskViewCamera) }
        let discoverySession = AVCaptureDevice.DiscoverySession(
            deviceTypes: types,
            mediaType: .video,
            position: .unspecified
        )

        return discoverySession.devices.map { device in
            CameraDevice(
                id: device.uniqueID,
                name: device.localizedName,
                localizedName: device.localizedName,
                position: device.position
            )
        }
    }

    /// Check if camera is available on this device
    /// - Returns: true if camera hardware is available
    public func isCameraAvailable() -> Bool {
        return !listAvailableCameras().isEmpty
    }

    /// Start a camera recording session with the given configuration
    /// - Parameters:
    ///   - config: Camera configuration
    ///   - outputURL: URL for output file
    /// - Returns: RecordingSession
    public func startRecording(
        config: CameraConfiguration,
        outputURL: URL
    ) async throws -> RecordingSession {
        // Check if recording is already in progress
        guard currentSession == nil else {
            throw CameraError.recordingAlreadyInProgress
        }

        // Check permissions
        let permission = await permissionManager.checkCameraPermission()
        guard permission == .authorized else {
            throw CameraError.permissionDenied
        }

        // Check camera availability
        guard isCameraAvailable() else {
            throw CameraError.cameraNotAvailable
        }

        // Get camera device
        let device: AVCaptureDevice
        if let deviceID = config.deviceID {
            guard let foundDevice = AVCaptureDevice(uniqueID: deviceID) else {
                throw CameraError.deviceNotFound
            }
            device = foundDevice
        } else {
            // System default (covers Macs whose only camera is external)
            guard let defaultDevice = AVCaptureDevice.default(for: .video) else {
                throw CameraError.cameraNotAvailable
            }
            device = defaultDevice
        }

        // Create session
        let session = RecordingSession()
        currentSession = session

        // Setup capture session
        let captureSession = AVCaptureSession()
        captureSession.sessionPreset = .high

        // Setup device input
        let deviceInput = try AVCaptureDeviceInput(device: device)
        guard captureSession.canAddInput(deviceInput) else {
            throw CameraError.failedToStartSession(underlying: CameraError.invalidConfiguration)
        }
        captureSession.addInput(deviceInput)

        // Configure device for specific frame rate
        try configureDevice(device, forFrameRate: config.frameRate)

        // Create output directory if needed
        let outputDirectory = outputURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

        // Setup asset writer
        let dimensions = config.resolutionPreset.dimensions
        let assetWriter = try createVideoWriter(
            outputURL: outputURL,
            width: dimensions.width,
            height: dimensions.height,
            frameRate: config.frameRate,
            codec: config.codec.codecType
        )

        guard let assetWriterInput = assetWriter.inputs.first else {
            throw CameraError.failedToCreateAssetWriter(underlying: NSError(domain: "CameraEngine", code: -1, userInfo: [NSLocalizedDescriptionKey: "Asset writer has no inputs"]))
        }
        session.setAssetWriter(assetWriter, input: assetWriterInput)
        session.setOutputURL(outputURL)

        // Setup video data output for pixel buffer delivery
        let videoDataOutput = AVCaptureVideoDataOutput()

        // IMPORTANT: AVCaptureVideoDataOutput does NOT retain its delegate.
        // We must keep a strong reference alive for the duration of the session.
        let writerHealth = CameraWriterHealth()
        session.setWriterHealth(writerHealth)
        let sampleDelegate = CameraSampleBufferDelegate(
            assetWriterInput: assetWriterInput,
            assetWriter: assetWriter,
            health: writerHealth
        )
        session.setSampleBufferDelegate(sampleDelegate)

        videoDataOutput.setSampleBufferDelegate(
            sampleDelegate,
            queue: DispatchQueue(label: "com.enginekit.camera.samplebuffer")
        )
        videoDataOutput.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ]
        videoDataOutput.alwaysDiscardsLateVideoFrames = false

        guard captureSession.canAddOutput(videoDataOutput) else {
            throw CameraError.failedToStartSession(underlying: CameraError.invalidConfiguration)
        }
        captureSession.addOutput(videoDataOutput)

        session.setCaptureSession(captureSession)

        // Start asset writer BEFORE capture session
        // Note: startSession is deferred to first frame in the delegate
        // to use the actual presentation timestamp as base
        assetWriter.startWriting()

        // Start capture session after writer is ready
        captureSession.startRunning()

        // Mark session as started
        session.markStarted(at: Date())
        installInterruptionMonitor(deviceID: device.uniqueID, captureSession: captureSession, session: session)

        // Start timer for duration tracking
        startDurationTimer(for: session)

        return session
    }

    /// Stop the current camera recording session
    /// - Parameter session: The session to stop
    /// - Returns: RecordingResult with path to recorded file
    public func stopRecording(session: RecordingSession, config: CameraConfiguration) async throws -> RecordingResult {
        guard currentSession?.id == session.id else {
            throw CameraError.recordingNotStarted
        }

        // An interruption already closed the track; the user's stop only collects it.
        guard session.isRecording || session.interruption != nil else {
            throw CameraError.recordingNotStarted
        }

        removeInterruptionMonitor()
        durationTimerTask?.cancel()
        durationTimerTask = nil

        if session.interruption == nil {
            session.markStopped()
            await closeWriter(session: session)
        } else {
            await interruptionCloseTask?.value
            interruptionCloseTask = nil
        }

        defer { currentSession = nil }
        return try Self.makeResult(session: session, config: config)
    }

    // MARK: - Private Helpers

    private func configureDevice(_ device: AVCaptureDevice, forFrameRate frameRate: Int) throws {
        try device.lockForConfiguration()

        // Find the best format for the desired frame rate
        var bestFormat: AVCaptureDevice.Format?
        var bestFrameRateRange: AVFrameRateRange?

        for format in device.formats {
            for range in format.videoSupportedFrameRateRanges {
                if range.maxFrameRate >= Double(frameRate) {
                    if bestFrameRateRange == nil || range.maxFrameRate > bestFrameRateRange!.maxFrameRate {
                        bestFormat = format
                        bestFrameRateRange = range
                    }
                }
            }
        }

        // Set format if found
        if let format = bestFormat,
           bestFrameRateRange != nil {
            device.activeFormat = format
            device.activeVideoMinFrameDuration = CMTime(value: 1, timescale: CMTimeScale(frameRate))
            device.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: CMTimeScale(frameRate))
        }

        device.unlockForConfiguration()
    }

    private func createVideoWriter(
        outputURL: URL,
        width: Int,
        height: Int,
        frameRate: Int,
        codec: AVVideoCodecType
    ) throws -> AVAssetWriter {
        // Create directory if needed
        try FileManager.default.createDirectory(
            at: outputURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        // Remove existing file if present (AVAssetWriter fails if file exists)
        if FileManager.default.fileExists(atPath: outputURL.path) {
            try FileManager.default.removeItem(at: outputURL)
        }

        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mov)

        var compressionSettings: [String: Any] = [
            AVVideoAverageBitRateKey: width * height * 3, // 3 Mbps for 720p, 6 Mbps for 1080p
            AVVideoExpectedSourceFrameRateKey: frameRate
        ]

        // Set profile level based on codec
        if codec == .h264 {
            compressionSettings[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
        }

        let videoSettings: [String: Any] = [
            AVVideoCodecKey: codec,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: compressionSettings
        ]

        let writerInput = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: videoSettings
        )
        writerInput.expectsMediaDataInRealTime = true

        if writer.canAdd(writerInput) {
            writer.add(writerInput)
        }

        return writer
    }

    private func startDurationTimer(for session: RecordingSession) {
        durationTimerTask?.cancel()
        durationTimerTask = Task {
            while !Task.isCancelled, session.isRecording {
                if let startTime = session.startTime {
                    session.updateDuration(Date().timeIntervalSince(startTime))
                }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }
    }
}
