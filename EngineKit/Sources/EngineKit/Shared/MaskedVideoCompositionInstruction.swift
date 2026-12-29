//
//  MaskedVideoCompositionInstruction.swift
//  EngineKit
//
//  Custom instruction that carries layout info for MaskedVideoCompositor.
//

@preconcurrency import AVFoundation
import AppKit
import CoreImage
import CoreGraphics

// MARK: - Custom Instruction

/// Custom instruction that carries layout info for the compositor
public class MaskedVideoCompositionInstruction: NSObject, AVVideoCompositionInstructionProtocol {
    public var timeRange: CMTimeRange
    public var enablePostProcessing: Bool = false
    public var containsTweening: Bool = true
    public var requiredSourceTrackIDs: [NSValue]?
    public var passthroughTrackID: CMPersistentTrackID = kCMPersistentTrackID_Invalid

    let screenTrackID: CMPersistentTrackID
    let cameraTrackID: CMPersistentTrackID?
    let renderSize: CGSize
    let screenTransform: CGAffineTransform
    /// Screen placement when it does not take the whole canvas (side-by-side).
    let screenFrame: CGRect?
    let cameraTransform: CGAffineTransform?
    let cameraRect: CGRect?
    let maskShape: PiPMaskShape
    let cornerRadius: CGFloat
    let layoutType: String
    /// A camera that fills the canvas would hide anything drawn under it.
    var leavesRoomUnderCamera: Bool { layoutType != "fullscreenCamera" }
    let screenMuted: Bool
    let videoCornerRadius: CGFloat
    let videoShadowIntensity: CGFloat
    let padding: CGFloat
    let backgroundType: String
    let backgroundValue: String
    let cameraBorderWidth: CGFloat
    let cameraBorderColor: String
    var overlays: [OverlayConfig]
    /// Visual effects to apply, filtered per-frame by target layer + time.
    /// Carried whole (like `overlays`/`zoomPlan`) and resolved at render time.
    let adjustments: [AdjustmentConfig]
    let staticContent: StaticClipContent?
    /// Effective zoom plan to apply for this instruction's time range.
    /// `nil` means no zoom. Already filtered by per-segment enabled state and
    /// gated by the player's `showZoom` toggle.
    let zoomPlan: ZoomPlanGenerator.ZoomPlan?
    /// Synthetic cursor path + click marks to draw on top of the frame.
    /// `nil` means no synthetic cursor (gated by `Project.SyntheticCursorConfig.enabled`).
    let cursorPlan: CursorPlan?
    let cursorConfig: Project.SyntheticCursorConfig?

    public enum StaticClipContent {
        case image(path: String)
        case color(hexColor: String)
    }

    /// An imported-video overlay source the compositor should composite above
    /// the screen/camera. Gaps in the track yield no source frame, so the
    /// overlay only shows while one of its clips is under the playhead.
    public struct VideoOverlaySource {
        /// Timeline window of one clip on this track, with its canvas placement.
        public struct ClipWindow {
            public let start: TimeInterval
            public let end: TimeInterval
            /// Normalized canvas rect (0-1, y from top). nil = fullscreen aspect-fit.
            public let position: CGRect?
            /// Per-clip visual effects (absolute-timeline windows) applied to the
            /// overlay image while this clip is active.
            public let adjustments: [AdjustmentConfig]

            public init(start: TimeInterval, end: TimeInterval, position: CGRect?, adjustments: [AdjustmentConfig] = []) {
                self.start = start
                self.end = end
                self.position = position
                self.adjustments = adjustments
            }
        }

        public let trackID: CMPersistentTrackID
        public let opacity: Double
        public let clipWindows: [ClipWindow]
        public let belowCamera: Bool

        public init(trackID: CMPersistentTrackID, opacity: Double, clipWindows: [ClipWindow] = [], belowCamera: Bool = false) {
            self.trackID = trackID
            self.opacity = opacity
            self.clipWindows = clipWindows
            self.belowCamera = belowCamera
        }

        /// Half-open like `CMTimeRange`: at a cut the next clip owns the frame, and a clip's end shows nothing of it.
        func window(at time: TimeInterval) -> ClipWindow? {
            clipWindows.first { time >= $0.start && time < $0.end }
        }
    }

    let videoOverlays: [VideoOverlaySource]
    let cameraLayer: CameraLayerRender
    /// Drawn above everything for the whole range.
    var watermark: CIImage?

    init(
        timeRange: CMTimeRange,
        screenTrackID: CMPersistentTrackID,
        cameraTrackID: CMPersistentTrackID?,
        renderSize: CGSize,
        screenTransform: CGAffineTransform,
        screenFrame: CGRect? = nil,
        cameraTransform: CGAffineTransform?,
        cameraRect: CGRect?,
        maskShape: PiPMaskShape,
        cornerRadius: CGFloat,
        layoutType: String,
        screenMuted: Bool = false,
        videoCornerRadius: CGFloat = 0,
        videoShadowIntensity: CGFloat = 0,
        padding: CGFloat = 0,
        backgroundType: String = "solid",
        backgroundValue: String = "#000000",
        cameraBorderWidth: CGFloat = 0,
        cameraBorderColor: String = "#FFFFFF",
        overlays: [OverlayConfig] = [],
        adjustments: [AdjustmentConfig] = [],
        staticContent: StaticClipContent? = nil,
        zoomPlan: ZoomPlanGenerator.ZoomPlan? = nil,
        videoOverlays: [VideoOverlaySource] = [],
        cursorPlan: CursorPlan? = nil,
        cursorConfig: Project.SyntheticCursorConfig? = nil,
        cameraLayer: CameraLayerRender = .off
    ) {
        self.timeRange = timeRange
        self.screenTrackID = screenTrackID
        self.cameraTrackID = cameraTrackID
        self.renderSize = renderSize
        self.screenTransform = screenTransform
        self.screenFrame = screenFrame
        self.cameraTransform = cameraTransform
        self.cameraRect = cameraRect
        self.maskShape = maskShape
        self.cornerRadius = cornerRadius
        self.layoutType = layoutType
        self.screenMuted = screenMuted
        self.videoCornerRadius = videoCornerRadius
        self.videoShadowIntensity = videoShadowIntensity
        self.padding = padding
        self.backgroundType = backgroundType
        self.backgroundValue = backgroundValue
        self.cameraBorderWidth = cameraBorderWidth
        self.cameraBorderColor = cameraBorderColor
        self.overlays = overlays
        self.adjustments = adjustments
        self.staticContent = staticContent
        self.zoomPlan = zoomPlan
        self.videoOverlays = videoOverlays
        self.cursorPlan = cursorPlan
        self.cursorConfig = cursorConfig
        self.cameraLayer = cameraLayer
        super.init()

        // An invalid screenTrackID means "no recording on the primary track"
        // (empty projects) — requiring a media-less track invalidates the whole
        // videoComposition with AVError -11800.
        var trackIDs: [NSValue] = []
        if screenTrackID != kCMPersistentTrackID_Invalid {
            trackIDs.append(screenTrackID as NSValue)
        }
        if let camID = cameraTrackID {
            trackIDs.append(camID as NSValue)
        }
        trackIDs.append(contentsOf: videoOverlays.map { $0.trackID as NSValue })
        self.requiredSourceTrackIDs = trackIDs
    }
}
