//
//  CaptureEngine+Configuration.swift
//  EngineKit
//

import Foundation
import ScreenCaptureKit
import AVFoundation

extension CaptureEngine {
    /// Configuration for capturing a specific source
    public struct CaptureConfiguration {
        /// Source type to capture
        public let sourceType: SourceType
        /// Display info (for display capture)
        public let display: SourceSelector.DisplaySource?
        /// Window info (for window capture)
        public let window: SourceSelector.WindowSource?
        /// Application info (for application capture)
        public let application: SourceSelector.ApplicationSource?
        /// Whether to capture system audio
        public let captureSystemAudio: Bool
        /// Frame rate for video capture
        public let frameRate: Int
        /// Output pixel format
        public let pixelFormat: OSType
        /// Output quality preset (scales down from native, never upscales)
        public let quality: RecordingQuality
        /// Capture only this region of the display, in display points with top-left origin.
        /// nil = full display.
        public let captureRect: CGRect?
        /// Hide the system cursor in the capture stream. Use when synthetic
        /// cursor rendering is enabled so the real cursor doesn't double up.
        public let hideSystemCursor: Bool
        /// CGWindowIDs (NSWindow.windowNumber) to leave out of a display capture, e.g. the REC indicator.
        public let excludedWindowIDs: [UInt32]

        public enum SourceType {
            case display
            case window
            case application
        }

        public init(
            sourceType: SourceType,
            display: SourceSelector.DisplaySource? = nil,
            window: SourceSelector.WindowSource? = nil,
            application: SourceSelector.ApplicationSource? = nil,
            captureSystemAudio: Bool = false,
            frameRate: Int = 60,
            pixelFormat: OSType = kCVPixelFormatType_32BGRA,
            quality: RecordingQuality = .native,
            captureRect: CGRect? = nil,
            hideSystemCursor: Bool = false,
            excludedWindowIDs: [UInt32] = []
        ) {
            self.sourceType = sourceType
            self.display = display
            self.window = window
            self.application = application
            self.captureSystemAudio = captureSystemAudio
            self.frameRate = frameRate
            self.pixelFormat = pixelFormat
            self.quality = quality
            self.captureRect = captureRect
            self.hideSystemCursor = hideSystemCursor
            self.excludedWindowIDs = excludedWindowIDs
        }
    }
}
