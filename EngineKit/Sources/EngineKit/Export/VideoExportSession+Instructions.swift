//
//  VideoExportSession+Instructions.swift
//  EngineKit
//
//  Split out of VideoExportSession+Composition.swift.
//  Per-segment masked and static-clip instruction builders for export.
//

import Foundation
import AVFoundation
import CoreGraphics

extension ExportEngine {
    // MARK: - Per-segment masked instructions

    func buildExportPerSegmentInstructions(
        project: Project,
        composition: AVComposition,
        videoTrack: AVMutableCompositionTrack,
        cameraTrack: AVMutableCompositionTrack,
        videoComposition: AVMutableVideoComposition,
        cameraSourceSize: CGSize,
        screenSourceSize: CGSize,
        screenTransform: CGAffineTransform,
        defaultCamera: Project.Canvas.Layout.CameraPosition,
        options: ExportOptions,
        videoOverlays: [MaskedVideoCompositionInstruction.VideoOverlaySource] = []
    ) -> [MaskedVideoCompositionInstruction] {
        var maskedInstructions: [MaskedVideoCompositionInstruction] = []
        let totalDuration = composition.duration
        let zoomPlan = options.applyZoom ? options.zoomPlan : nil
        let cursorPlan = options.cursorPlan

        for (i, segment) in project.timeline.segments.enumerated() {
            let segCamera = segment.cameraPosition ?? defaultCamera
            let segCameraTransform = PreviewEngine.cameraTransform(
                position: segCamera,
                camSourceSize: cameraSourceSize,
                renderSize: videoComposition.renderSize
            )

            let segFrame = project.canvas.layout.screenFrame(
                sourceSize: screenSourceSize, canvas: videoComposition.renderSize, camera: segCamera
            )
            let segScreenTransform = segFrame.map {
                Project.Canvas.Layout.fit(CGRect(origin: .zero, size: screenSourceSize), into: $0)
            } ?? screenTransform

            let segStart: CMTime
            if let prev = maskedInstructions.last {
                segStart = CMTimeRangeGetEnd(prev.timeRange)
            } else {
                segStart = .zero
            }
            let segEnd: CMTime
            if i == project.timeline.segments.count - 1 {
                segEnd = totalDuration
            } else {
                segEnd = CMTime(seconds: segment.timelineIn + segment.timelineDuration, preferredTimescale: 600)
            }
            let segDuration = CMTimeSubtract(segEnd, segStart)

            maskedInstructions.append(MaskedVideoCompositionInstruction(
                timeRange: CMTimeRangeMake(start: segStart, duration: segDuration),
                screenTrackID: videoTrack.trackID,
                cameraTrackID: cameraTrack.trackID,
                renderSize: videoComposition.renderSize,
                screenTransform: segScreenTransform,
                screenFrame: segFrame,
                cameraTransform: segCameraTransform,
                cameraRect: CGRect(x: segCamera.x, y: segCamera.y, width: segCamera.w, height: segCamera.h),
                maskShape: segCamera.maskShape,
                cornerRadius: CGFloat(segCamera.cornerRadius),
                layoutType: project.canvas.layout.type,
                videoCornerRadius: CGFloat(project.canvas.videoCornerRadius),
                videoShadowIntensity: CGFloat(project.canvas.videoShadowIntensity),
                padding: CGFloat(project.canvas.padding),
                backgroundType: project.canvas.background.type,
                backgroundValue: project.canvas.background.value,
                cameraBorderWidth: CGFloat(segCamera.borderWidth),
                cameraBorderColor: segCamera.borderColor,
                adjustments: project.adjustmentConfigs,
                zoomPlan: zoomPlan,
                videoOverlays: videoOverlays,
                cursorPlan: cursorPlan,
                cursorConfig: project.syntheticCursor,
                cameraLayer: .export(project)
            ))
        }

        return maskedInstructions
    }

    // MARK: - Static clip path (image/color cards, import-only projects)

    /// Build compositor instructions that interleave static content (image/color)
    /// with background/overlay-only ranges — the export counterpart of the
    /// preview's `buildStaticClipInstructions`.
    func buildStaticExportInstructions(
        project: Project,
        composition: AVComposition,
        staticClips: [CompositionBuilder.StaticClipInfo],
        renderSize: CGSize,
        projectDirectory: URL,
        options: ExportOptions,
        videoOverlays: [MaskedVideoCompositionInstruction.VideoOverlaySource]
    ) -> [AVVideoCompositionInstructionProtocol] {
        let screenTrackID = composition.tracks(withMediaType: .video).first?.trackID ?? kCMPersistentTrackID_Invalid
        let overlayConfigs = project.overlayConfigs
        let zoomPlan = options.applyZoom ? options.zoomPlan : nil
        let cursorPlan = options.cursorPlan
        let total = composition.duration
        var instructions: [AVVideoCompositionInstructionProtocol] = []
        var coveredEnd = CMTime.zero

        let ordered = staticClips.sorted { CMTimeCompare($0.timeRange.start, $1.timeRange.start) < 0 }
        for info in ordered {
            let start = info.timeRange.start
            let end = CMTimeRangeGetEnd(info.timeRange)

            // Background/overlay-only gap before this static clip.
            if CMTimeCompare(coveredEnd, start) < 0 {
                instructions.append(makeStaticGapInstruction(
                    timeRange: CMTimeRangeMake(start: coveredEnd, duration: CMTimeSubtract(start, coveredEnd)),
                    screenTrackID: screenTrackID, renderSize: renderSize, project: project,
                    overlays: overlayConfigs, zoomPlan: zoomPlan, cursorPlan: cursorPlan, videoOverlays: videoOverlays))
            }

            let staticContent: MaskedVideoCompositionInstruction.StaticClipContent
            switch info.clip.content {
            case .image(let ref):
                staticContent = .image(path: projectDirectory.appendingPathComponent(ref.path).path)
            case .color(let ref):
                staticContent = .color(hexColor: ref.hexColor)
            default:
                coveredEnd = end
                continue
            }

            instructions.append(MaskedVideoCompositionInstruction(
                timeRange: info.timeRange,
                screenTrackID: screenTrackID,
                cameraTrackID: nil,
                renderSize: renderSize,
                screenTransform: .identity,
                cameraTransform: nil,
                cameraRect: nil,
                maskShape: .none,
                cornerRadius: 0,
                layoutType: "static",
                backgroundType: project.canvas.background.type,
                backgroundValue: project.canvas.background.value,
                overlays: overlayConfigs,
                adjustments: project.adjustmentConfigs,
                staticContent: staticContent,
                videoOverlays: videoOverlays,
                cursorPlan: nil,
                cursorConfig: nil
            ))
            coveredEnd = end
        }

        if CMTimeCompare(coveredEnd, total) < 0 {
            instructions.append(makeStaticGapInstruction(
                timeRange: CMTimeRangeMake(start: coveredEnd, duration: CMTimeSubtract(total, coveredEnd)),
                screenTrackID: screenTrackID, renderSize: renderSize, project: project,
                overlays: overlayConfigs, zoomPlan: zoomPlan, cursorPlan: cursorPlan, videoOverlays: videoOverlays))
        }

        return instructions
    }

    /// A compositor instruction for a range with no static card — draws the
    /// background (and any video overlays) over the empty screen track.
    func makeStaticGapInstruction(
        timeRange: CMTimeRange,
        screenTrackID: CMPersistentTrackID,
        renderSize: CGSize,
        project: Project,
        overlays: [OverlayConfig],
        zoomPlan: ZoomPlanGenerator.ZoomPlan?,
        cursorPlan: CursorPlan?,
        videoOverlays: [MaskedVideoCompositionInstruction.VideoOverlaySource]
    ) -> MaskedVideoCompositionInstruction {
        MaskedVideoCompositionInstruction(
            timeRange: timeRange,
            screenTrackID: screenTrackID,
            cameraTrackID: nil,
            renderSize: renderSize,
            screenTransform: .identity,
            cameraTransform: nil,
            cameraRect: nil,
            maskShape: .none,
            cornerRadius: 0,
            layoutType: project.canvas.layout.type,
            videoCornerRadius: CGFloat(project.canvas.videoCornerRadius),
            videoShadowIntensity: CGFloat(project.canvas.videoShadowIntensity),
            padding: CGFloat(project.canvas.padding),
            backgroundType: project.canvas.background.type,
            backgroundValue: project.canvas.background.value,
            overlays: overlays,
            adjustments: project.adjustmentConfigs,
            zoomPlan: zoomPlan,
            videoOverlays: videoOverlays,
            cursorPlan: cursorPlan,
            cursorConfig: project.syntheticCursor,
            cameraLayer: .export(project)
        )
    }
}
