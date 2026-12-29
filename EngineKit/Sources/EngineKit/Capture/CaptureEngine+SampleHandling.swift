//
//  CaptureEngine+SampleHandling.swift
//  EngineKit
//

import Foundation
import ScreenCaptureKit
import AVFoundation

extension CaptureEngine {
    func handleSampleBuffer(_ sampleBuffer: CMSampleBuffer) {
        guard let session = currentSession,
              session.isRecording else {
            return
        }

        guard let formatDescription = sampleBuffer.formatDescription else { return }

        let mediaType = CMFormatDescriptionGetMediaType(formatDescription)

        switch mediaType {
        case kCMMediaType_Video:
            videoFrameCount += 1

            // Stop trying to append once the writer has failed — otherwise we flood logs
            // with thousands of identical failures for a recording that's already lost.
            if session.videoWriterFailed { return }

            // ScreenCaptureKit also delivers status-only samples (idle screen) with no image.
            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

            let presentationTime = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)

            if session.getFirstVideoTimestamp() == nil {
                session.setFirstVideoTimestamp(presentationTime)
                if let writer = session.getVideoWriter() {
                    writer.startSession(atSourceTime: .zero)
                    logger.debug("Video session started")
                }
            }

            guard let firstTimestamp = session.getFirstVideoTimestamp() else { return }
            let relativeTime = CMTimeSubtract(presentationTime, firstTimestamp)

            if let adaptor = session.getPixelBufferAdaptor(),
               adaptor.assetWriterInput.isReadyForMoreMediaData {
                let success = adaptor.append(pixelBuffer, withPresentationTime: relativeTime)
                if !success, let writer = session.getVideoWriter() {
                    handleVideoWriterFailure(writer: writer, session: session, frame: videoFrameCount)
                } else if videoFrameCount % 60 == 1, let writer = session.getVideoWriter(), writer.status != .writing {
                    // Defensive: sometimes the writer transitions to .failed without
                    // append() returning false (observed in B1 ultrawide bug + CMIO
                    // background-replacement noise). Sample status periodically so we
                    // catch the stealth failure instead of accumulating doomed frames.
                    handleVideoWriterFailure(writer: writer, session: session, frame: videoFrameCount)
                }
            } else {
                if videoFrameCount < 10 {
                    logger.warning("Video input not ready for more data at frame \(self.videoFrameCount)")
                }
            }

        case kCMMediaType_Audio:
            audioFrameCount += 1

            let presentationTime = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)

            if session.getFirstAudioTimestamp() == nil {
                session.setFirstAudioTimestamp(presentationTime)
                if let writer = session.getAudioWriter() {
                    writer.startSession(atSourceTime: .zero)
                    logger.debug("Audio session started")
                }
            }

            guard let firstAudioTimestamp = session.getFirstAudioTimestamp() else { return }

            let sampleCount = CMSampleBufferGetNumSamples(sampleBuffer)
            var neededTimingEntryCount = 0
            var timingInfos = Array(
                repeating: CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: .invalid, decodeTimeStamp: .invalid),
                count: sampleCount
            )
            CMSampleBufferGetSampleTimingInfoArray(
                sampleBuffer,
                entryCount: sampleCount,
                arrayToFill: &timingInfos,
                entriesNeededOut: &neededTimingEntryCount
            )
            if neededTimingEntryCount > 0 {
                for i in 0..<neededTimingEntryCount {
                    timingInfos[i].presentationTimeStamp = CMTimeSubtract(timingInfos[i].presentationTimeStamp, firstAudioTimestamp)
                    if timingInfos[i].decodeTimeStamp.isValid {
                        timingInfos[i].decodeTimeStamp = CMTimeSubtract(timingInfos[i].decodeTimeStamp, firstAudioTimestamp)
                    }
                }
            }

            var adjustedSampleBuffer: CMSampleBuffer?
            let copyStatus = CMSampleBufferCreateCopyWithNewTiming(
                allocator: kCFAllocatorDefault,
                sampleBuffer: sampleBuffer,
                sampleTimingEntryCount: neededTimingEntryCount,
                sampleTimingArray: timingInfos,
                sampleBufferOut: &adjustedSampleBuffer
            )
            guard copyStatus == noErr, let adjustedSampleBuffer else {
                if audioFrameCount < 10 {
                    logger.error("Failed to retime audio sample buffer: \(copyStatus)")
                }
                return
            }

            if session.audioWriterFailed { return }

            if let audioInput = session.getAudioInput(),
               audioInput.isReadyForMoreMediaData {
                let success = audioInput.append(adjustedSampleBuffer)
                if !success, let writer = session.getAudioWriter() {
                    handleAudioWriterFailure(writer: writer, session: session, frame: audioFrameCount)
                } else if audioFrameCount % 100 == 1, let writer = session.getAudioWriter(), writer.status != .writing {
                    handleAudioWriterFailure(writer: writer, session: session, frame: audioFrameCount)
                }
            }

        default:
            break
        }

    }

    private func handleVideoWriterFailure(
        writer: AVAssetWriter,
        session: CaptureEngine.RecordingSession,
        frame: Int
    ) {
        logFullWriterError(kind: "video", writer: writer, frame: frame)
        session.markVideoWriterFailed(writer.error)
        // Stop the stream so we don't keep burning CPU on a doomed recording.
        if let stream = session.getStream() {
            Task { try? await stream.stopCapture() }
        }
    }

    private func handleAudioWriterFailure(
        writer: AVAssetWriter,
        session: CaptureEngine.RecordingSession,
        frame: Int
    ) {
        logFullWriterError(kind: "audio", writer: writer, frame: frame)
        session.markAudioWriterFailed(writer.error)
    }

    private func logFullWriterError(kind: String, writer: AVAssetWriter, frame: Int) {
        let status = writer.status.rawValue
        if let nsError = writer.error as NSError? {
            logger.error("\(kind) writer failed at frame \(frame). status=\(status) domain=\(nsError.domain) code=\(nsError.code) desc=\(nsError.localizedDescription) userInfo=\(nsError.userInfo)")
        } else {
            logger.error("\(kind) writer failed at frame \(frame). status=\(status) error=none")
        }
    }
}
