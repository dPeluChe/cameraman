//
//  CaptureEngine+RecordingSession.swift
//  EngineKit
//

import Foundation
import ScreenCaptureKit
import AVFoundation

extension CaptureEngine {
    /// Recording session.
    ///
    /// `@unchecked Sendable`: this class holds mutable state (writers,
    /// timestamps, error flags) but every read/write is funneled through
    /// the parent `CaptureEngine` actor — callers obtain the session via
    /// `actor`-isolated methods (`startRecording`/`stopRecording`/etc.)
    /// and the session never exposes setters publicly. Marking it as
    /// `@unchecked Sendable` lets the actor pass it across isolation
    /// boundaries without warnings under Swift 6 strict concurrency.
    /// If we ever expose mutation from outside the actor, this annotation
    /// must be removed and the session re-modeled (e.g. as its own actor).
    public final class RecordingSession: Identifiable, @unchecked Sendable {
        public let id: UUID
        public private(set) var isRecording: Bool = false
        public private(set) var startTime: Date?
        public private(set) var duration: TimeInterval = 0
        public private(set) var error: Error?
        public private(set) var videoWriterFailed: Bool = false
        public private(set) var audioWriterFailed: Bool = false

        private var outputStream: SCStream?
        private var videoOutput: AVAssetWriter?
        private var audioOutput: AVAssetWriter?
        private var videoInput: AVAssetWriterInput?
        private var audioInput: AVAssetWriterInput?
        private var pixelBufferAdaptor: AVAssetWriterInputPixelBufferAdaptor?
        private var sessionStartTime: CMTime?
        private var firstVideoTimestamp: CMTime?
        private var firstAudioTimestamp: CMTime?
        private var videoOutputURL: URL?
        private var audioOutputURL: URL?

        internal init(id: UUID = UUID()) {
            self.id = id
        }

        internal func setStream(_ stream: SCStream) {
            self.outputStream = stream
        }

        internal func setVideoWriter(_ writer: AVAssetWriter, input: AVAssetWriterInput, adaptor: AVAssetWriterInputPixelBufferAdaptor) {
            self.videoOutput = writer
            self.videoInput = input
            self.pixelBufferAdaptor = adaptor
            self.videoOutputURL = writer.outputURL
        }

        internal func setAudioWriter(_ writer: AVAssetWriter, input: AVAssetWriterInput) {
            self.audioOutput = writer
            self.audioInput = input
            self.audioOutputURL = writer.outputURL
        }

        internal func markStarted(at time: Date) {
            self.startTime = time
            self.isRecording = true
            self.sessionStartTime = CMTime(seconds: 0, preferredTimescale: 600)
        }

        internal func updateDuration(_ elapsed: TimeInterval) {
            self.duration = elapsed
        }

        internal func markStopped() {
            self.isRecording = false
        }

        internal func setError(_ error: Error) {
            self.error = error
            self.isRecording = false
        }

        internal func markVideoWriterFailed(_ error: Error?) {
            guard !videoWriterFailed else { return }
            videoWriterFailed = true
            if self.error == nil, let error = error {
                self.error = error
            }
        }

        internal func markAudioWriterFailed(_ error: Error?) {
            guard !audioWriterFailed else { return }
            audioWriterFailed = true
            if self.error == nil, let error = error {
                self.error = error
            }
        }

        internal func getVideoWriter() -> AVAssetWriter? { videoOutput }
        internal func getAudioWriter() -> AVAssetWriter? { audioOutput }
        internal func getVideoInput() -> AVAssetWriterInput? { videoInput }
        internal func getAudioInput() -> AVAssetWriterInput? { audioInput }
        internal func getPixelBufferAdaptor() -> AVAssetWriterInputPixelBufferAdaptor? { pixelBufferAdaptor }
        internal func getSessionStartTime() -> CMTime? { sessionStartTime }
        internal func getFirstVideoTimestamp() -> CMTime? { firstVideoTimestamp }
        internal func setFirstVideoTimestamp(_ timestamp: CMTime) { firstVideoTimestamp = timestamp }
        internal func getFirstAudioTimestamp() -> CMTime? { firstAudioTimestamp }
        internal func setFirstAudioTimestamp(_ timestamp: CMTime) { firstAudioTimestamp = timestamp }
        internal func getStream() -> SCStream? { outputStream }
        internal func getVideoOutputURL() -> URL? { videoOutputURL }
        internal func getAudioOutputURL() -> URL? { audioOutputURL }
    }
}
