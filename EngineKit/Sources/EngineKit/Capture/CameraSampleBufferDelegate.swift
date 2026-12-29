//
//  CameraSampleBufferDelegate.swift
//  EngineKit
//
//  Extracted from CameraEngine.swift — receives camera frames and appends them to the writer.
//

import Foundation
import AVFoundation
import os.log

final class CameraSampleBufferDelegate: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    private let assetWriterInput: AVAssetWriterInput
    private let assetWriter: AVAssetWriter
    private let health: CameraWriterHealth
    private let logger = Logger(subsystem: "com.projectstudio.enginekit", category: "CameraCapture")
    private var frameCount: Int = 0
    private var firstPresentationTime: CMTime?

    init(assetWriterInput: AVAssetWriterInput, assetWriter: AVAssetWriter, health: CameraWriterHealth) {
        self.assetWriterInput = assetWriterInput
        self.assetWriter = assetWriter
        self.health = health
    }

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard !health.hasFailed else { return }

        guard health.observe(status: assetWriter.status, error: assetWriter.error) else {
            logger.error("Camera writer failed: \(self.health.failureReason ?? "unknown")")
            return
        }

        guard assetWriterInput.isReadyForMoreMediaData else {
            return
        }

        guard CMSampleBufferDataIsReady(sampleBuffer) else {
            return
        }

        let presentationTime = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)

        // Record first frame's timestamp to use as base offset
        if firstPresentationTime == nil {
            firstPresentationTime = presentationTime
            // Re-start session at this timestamp so all frames are relative
            assetWriter.startSession(atSourceTime: presentationTime)
            logger.debug("Camera first frame PTS: \(presentationTime.seconds)s")
        }

        // Append original sample buffer directly — timestamps are already valid
        // relative to the session start time we just set
        if assetWriterInput.append(sampleBuffer) {
            frameCount += 1
        } else {
            health.noteAppendFailed(status: assetWriter.status, error: assetWriter.error)
            logger.error("Camera append failed at frame \(self.frameCount): \(self.health.failureReason ?? "unknown")")
        }
    }
}
