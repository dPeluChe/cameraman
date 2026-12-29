//
//  VideoExportSession+Composition.swift
//  EngineKit
//
//  Extracted from VideoExportSession.swift (Phase 1 refactor, v0.5.1).
//  Builds the AVMutableVideoComposition for export, handling fullscreen-camera,
//  standard, and per-segment masked paths.
//

import Foundation
import AVFoundation
import CoreGraphics

extension ExportEngine {
    /// Stage 4: Produce the AVMutableVideoComposition used by the export session.
    func buildExportVideoComposition(
        project originalProject: Project,
        preset: ExportPreset,
        options: ExportOptions,
        compositionResult: CompositionBuilder.Result,
        primarySources: Project.Sources,
        projectDirectory: URL
    ) async throws -> AVMutableVideoComposition {
        let videoComposition = try await buildBaseVideoComposition(
            project: originalProject, preset: preset, options: options, compositionResult: compositionResult,
            primarySources: primarySources, projectDirectory: projectDirectory
        )
        // The compositor draws them here as in the preview, so an export looks like the editor.
        let overlays = originalProject.overlayConfigs
        let watermark = options.includeCameramanWatermark ? await cameramanWatermarkImage(
            renderSize: videoComposition.renderSize,
            onLeft: Self.cameraCoversBottomRight(originalProject, options: options)
        ) : nil
        for case let instruction as MaskedVideoCompositionInstruction in videoComposition.instructions {
            instruction.overlays = overlays
            instruction.watermark = watermark
        }
        return videoComposition
    }

    static func cameraCoversBottomRight(_ project: Project, options: ExportOptions) -> Bool {
        guard project.hasCamera, options.videoMuteState?.cameraMuted != true,
              options.videoMuteState?.screenMuted != true, let camera = project.canvas.layout.camera else { return false }
        return camera.x + camera.w > 0.7 && camera.y + camera.h > 0.85
    }

    private func needsBurnIn(_ project: Project, _ options: ExportOptions) -> Bool {
        options.includeCameramanWatermark || !project.overlayConfigs.isEmpty
    }

    private func buildBaseVideoComposition(
        project originalProject: Project,
        preset: ExportPreset,
        options: ExportOptions,
        compositionResult: CompositionBuilder.Result,
        primarySources: Project.Sources,
        projectDirectory: URL
    ) async throws -> AVMutableVideoComposition {
        logger.debug("Setting up video composition with preset: \(preset.name)")
        // The helpers below read the project directly; give custom accessories absolute paths once, here.
        let project = originalProject.resolvingAccessoryPaths(in: projectDirectory)

        let composition = compositionResult.composition
        let videoTrack = compositionResult.videoTrack
        let cameraTrack = compositionResult.cameraTrack

        let videoComposition = AVMutableVideoComposition()
        videoComposition.renderSize = CoreFoundation.CGSize(
            width: CGFloat(preset.output.width),
            height: CGFloat(preset.output.height)
        )
        videoComposition.frameDuration = CMTime(value: 1, timescale: Int32(preset.output.fps))

        logger.debug("Render size: \(preset.output.width)x\(preset.output.height) @ \(preset.output.fps)fps")

        let screenMuted = options.videoMuteState?.screenMuted ?? false
        let cameraMuted = options.videoMuteState?.cameraMuted ?? false
        let videoOverlays = compositionResult.videoOverlaySources

        // Static clips (image/color cards) need the custom compositor to draw them
        // — there's no media track to layer. Mirrors the preview's static path and
        // makes import-only projects (no recording) exportable.
        if !compositionResult.staticClips.isEmpty {
            videoComposition.customVideoCompositorClass = MaskedVideoCompositor.self
            videoComposition.instructions = buildStaticExportInstructions(
                project: project,
                composition: composition,
                staticClips: compositionResult.staticClips,
                renderSize: videoComposition.renderSize,
                projectDirectory: projectDirectory,
                options: options,
                videoOverlays: videoOverlays
            )
            return videoComposition
        }

        if screenMuted, let cameraTrack = cameraTrack, !cameraMuted {
            applyFullscreenCameraInstructions(
                videoComposition: videoComposition,
                composition: composition,
                videoTrack: videoTrack,
                cameraTrack: cameraTrack,
                project: project,
                primarySources: primarySources,
                options: options,
                videoOverlays: videoOverlays
            )
        } else {
            try await applyStandardExportInstructions(
                videoComposition: videoComposition,
                composition: composition,
                videoTrack: videoTrack,
                cameraTrack: cameraTrack,
                screenMuted: screenMuted,
                cameraMuted: cameraMuted,
                project: project,
                primarySources: primarySources,
                options: options,
                videoOverlays: videoOverlays
            )
        }

        return videoComposition
    }

    // MARK: - Fullscreen camera path

    /// Screen is muted and camera is visible: render the camera fullscreen, with optional mask.
    private func applyFullscreenCameraInstructions(
        videoComposition: AVMutableVideoComposition,
        composition: AVComposition,
        videoTrack: AVMutableCompositionTrack,
        cameraTrack: AVMutableCompositionTrack,
        project: Project,
        primarySources: Project.Sources,
        options: ExportOptions,
        videoOverlays: [MaskedVideoCompositionInstruction.VideoOverlaySource] = []
    ) {
        let layerInstruction = AVMutableVideoCompositionLayerInstruction(assetTrack: videoTrack)
        layerInstruction.setOpacity(0, at: .zero)

        let trackSize = cameraTrack.naturalSize
        let cameraSourceSize = CoreFoundation.CGSize(
            width: trackSize.width > 0 ? trackSize.width : CGFloat(primarySources.camera?.size.w ?? 1280),
            height: trackSize.height > 0 ? trackSize.height : CGFloat(primarySources.camera?.size.h ?? 720)
        )
        let camScale = min(
            videoComposition.renderSize.width / cameraSourceSize.width,
            videoComposition.renderSize.height / cameraSourceSize.height
        )
        let camOffX = (videoComposition.renderSize.width - cameraSourceSize.width * camScale) / 2
        let camOffY = (videoComposition.renderSize.height - cameraSourceSize.height * camScale) / 2
        var cameraTransform = CGAffineTransform.identity
        cameraTransform = cameraTransform.translatedBy(x: camOffX, y: camOffY)
        cameraTransform = cameraTransform.scaledBy(x: camScale, y: camScale)

        let maskShape = project.canvas.layout.camera?.maskShape ?? .none
        let cornerRadius = project.canvas.layout.camera?.cornerRadius ?? 0
        let cursorPlan = options.cursorPlan
        let cursorEnabled = project.syntheticCursor?.enabled == true && cursorPlan != nil

        if maskShape != .none || !videoOverlays.isEmpty || project.hasVisualAdjustments || project.hasCameraEffects || cursorEnabled || needsBurnIn(project, options) {
            let maskedInstruction = MaskedVideoCompositionInstruction(
                timeRange: CMTimeRangeMake(start: .zero, duration: composition.duration),
                screenTrackID: videoTrack.trackID,
                cameraTrackID: cameraTrack.trackID,
                renderSize: videoComposition.renderSize,
                screenTransform: .identity,
                cameraTransform: cameraTransform,
                cameraRect: CGRect(x: 0, y: 0, width: 1, height: 1),
                maskShape: maskShape,
                cornerRadius: CGFloat(cornerRadius),
                layoutType: "fullscreenCamera",
                screenMuted: true,
                adjustments: project.adjustmentConfigs,
                zoomPlan: options.applyZoom ? options.zoomPlan : nil,
                videoOverlays: videoOverlays,
                cursorPlan: cursorPlan,
                cursorConfig: project.syntheticCursor,
                cameraLayer: .export(project)
            )
            videoComposition.customVideoCompositorClass = MaskedVideoCompositor.self
            videoComposition.instructions = [maskedInstruction]
        } else {
            let instruction = AVMutableVideoCompositionInstruction()
            instruction.timeRange = CMTimeRangeMake(start: .zero, duration: composition.duration)

            let cameraLayerInstruction = AVMutableVideoCompositionLayerInstruction(assetTrack: cameraTrack)
            cameraLayerInstruction.setTransform(cameraTransform, at: .zero)
            instruction.layerInstructions = [cameraLayerInstruction, layerInstruction]
            videoComposition.instructions = [instruction]
        }
    }

    // MARK: - Standard path (screen visible, optional camera overlay)

    private func applyStandardExportInstructions(
        videoComposition: AVMutableVideoComposition,
        composition: AVComposition,
        videoTrack: AVMutableCompositionTrack,
        cameraTrack: AVMutableCompositionTrack?,
        screenMuted: Bool,
        cameraMuted: Bool,
        project: Project,
        primarySources: Project.Sources,
        options: ExportOptions,
        videoOverlays: [MaskedVideoCompositionInstruction.VideoOverlaySource] = []
    ) async throws {
        let cursorPlan = options.cursorPlan
        let cursorEnabled = project.syntheticCursor?.enabled == true && cursorPlan != nil
        let forceCompositor = !videoOverlays.isEmpty || project.hasMixedScreenResolutions
            || project.hasVisualAdjustments || project.hasCameraEffects || cursorEnabled || needsBurnIn(project, options)
        // Empty primary track (no recording): never reference it as a source.
        let screenTrackID = videoTrack.segments.isEmpty ? kCMPersistentTrackID_Invalid : videoTrack.trackID
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRangeMake(start: .zero, duration: composition.duration)

        let layerInstruction = AVMutableVideoCompositionLayerInstruction(assetTrack: videoTrack)
        if screenMuted {
            layerInstruction.setOpacity(0, at: .zero)
        }

        // Downscale from native resolution to output resolution.
        // NOTE: all clips are assumed to share the resolution of the primary sources.
        let sourceSize = CoreFoundation.CGSize(
            width: CGFloat(primarySources.screen.size.w),
            height: CGFloat(primarySources.screen.size.h)
        )
        logger.debug("Source size: \(primarySources.screen.size.w)x\(primarySources.screen.size.h)")

        // Side-by-side takes a column only while there is a camera to fill the other one.
        let cameraShown = !cameraMuted && cameraTrack != nil
        let screenFrame = cameraShown
            ? project.canvas.layout.screenFrame(sourceSize: sourceSize, canvas: videoComposition.renderSize)
            : nil
        let screenRect = CGRect(origin: .zero, size: sourceSize)
        let transform = screenFrame.map { Project.Canvas.Layout.fit(screenRect, into: $0) } ?? calculateDownscaleTransform(
            from: sourceSize,
            to: videoComposition.renderSize,
            contentMode: project.canvas.background.fitMode ?? "fill"
        )

        if options.applyZoom, let zoomPlan = options.zoomPlan {
            logger.debug("Applying zoom transforms with \(zoomPlan.keyframes.count) keyframes")
            try await applyZoomTransforms(
                to: layerInstruction,
                zoomPlan: zoomPlan,
                baseTransform: transform,
                sourceSize: sourceSize,
                renderSize: videoComposition.renderSize,
                compositionDuration: composition.duration
            )
        } else {
            layerInstruction.setTransform(transform, at: .zero)
        }

        // Optional camera overlay
        if !cameraMuted, let cameraTrack = cameraTrack, let defaultCamera = project.canvas.layout.camera {
            let trackSize = cameraTrack.naturalSize
            let cameraSourceSize = CoreFoundation.CGSize(
                width: trackSize.width > 0 ? trackSize.width : CGFloat(primarySources.camera?.size.w ?? 1280),
                height: trackSize.height > 0 ? trackSize.height : CGFloat(primarySources.camera?.size.h ?? 720)
            )

            let hasPerSegmentCamera = project.timeline.segments.contains { $0.cameraPosition != nil }

            if hasPerSegmentCamera || defaultCamera.maskShape != .none || project.hasCameraEffects {
                let maskedInstructions = buildExportPerSegmentInstructions(
                    project: project,
                    composition: composition,
                    videoTrack: videoTrack,
                    cameraTrack: cameraTrack,
                    videoComposition: videoComposition,
                    cameraSourceSize: cameraSourceSize,
                    screenSourceSize: sourceSize,
                    screenTransform: transform,
                    defaultCamera: defaultCamera,
                    options: options,
                    videoOverlays: videoOverlays
                )
                videoComposition.customVideoCompositorClass = MaskedVideoCompositor.self
                videoComposition.instructions = maskedInstructions
                logger.debug("Export: \(maskedInstructions.count) per-segment compositor instructions")
            } else if forceCompositor {
                // Imported-video overlays / mixed-resolution timelines need the custom compositor
                let cameraTransform = calculateCameraOverlayTransform(
                    cameraPosition: defaultCamera,
                    cameraSourceSize: cameraSourceSize,
                    renderSize: videoComposition.renderSize
                )
                applyCompositorInstruction(
                    videoComposition: videoComposition,
                    composition: composition,
                    project: project,
                    screenTrackID: screenTrackID,
                    cameraTrackID: cameraTrack.trackID,
                    screenTransform: transform,
                    screenFrame: screenFrame,
                    cameraTransform: cameraTransform,
                    screenMuted: screenMuted,
                    options: options,
                    videoOverlays: videoOverlays
                )
            } else {
                // Standard PiP (no mask, uniform across timeline).
                let cameraTransform = calculateCameraOverlayTransform(
                    cameraPosition: defaultCamera,
                    cameraSourceSize: cameraSourceSize,
                    renderSize: videoComposition.renderSize
                )
                let cameraLayerInstruction = AVMutableVideoCompositionLayerInstruction(assetTrack: cameraTrack)
                cameraLayerInstruction.setTransform(cameraTransform, at: .zero)
                instruction.layerInstructions = [cameraLayerInstruction, layerInstruction]
                videoComposition.instructions = [instruction]
            }
        } else if forceCompositor {
            applyCompositorInstruction(
                videoComposition: videoComposition,
                composition: composition,
                project: project,
                screenTrackID: screenTrackID,
                cameraTrackID: nil,
                screenTransform: transform,
                cameraTransform: nil,
                screenMuted: screenMuted,
                options: options,
                videoOverlays: videoOverlays
            )
        } else {
            instruction.layerInstructions = [layerInstruction]
            videoComposition.instructions = [instruction]
        }
    }

    /// Single full-range compositor instruction — used when imported-video overlays
    /// force the custom compositor on what would otherwise be a layer-instruction path.
    private func applyCompositorInstruction(
        videoComposition: AVMutableVideoComposition,
        composition: AVComposition,
        project: Project,
        screenTrackID: CMPersistentTrackID,
        cameraTrackID: CMPersistentTrackID?,
        screenTransform: CGAffineTransform,
        screenFrame: CGRect? = nil,
        cameraTransform: CGAffineTransform?,
        screenMuted: Bool,
        options: ExportOptions,
        videoOverlays: [MaskedVideoCompositionInstruction.VideoOverlaySource]
    ) {
        let cursorPlan = options.cursorPlan
        let maskedInstruction = MaskedVideoCompositionInstruction(
            timeRange: CMTimeRangeMake(start: .zero, duration: composition.duration),
            screenTrackID: screenTrackID,
            cameraTrackID: cameraTrackID,
            renderSize: videoComposition.renderSize,
            screenTransform: screenTransform,
            screenFrame: screenFrame,
            cameraTransform: cameraTransform,
            cameraRect: nil,
            maskShape: .none,
            cornerRadius: 0,
            layoutType: project.canvas.layout.type,
            screenMuted: screenMuted,
            videoCornerRadius: CGFloat(project.canvas.videoCornerRadius),
            videoShadowIntensity: CGFloat(project.canvas.videoShadowIntensity),
            padding: CGFloat(project.canvas.padding),
            backgroundType: project.canvas.background.type,
            backgroundValue: project.canvas.background.value,
            adjustments: project.adjustmentConfigs,
            zoomPlan: options.applyZoom ? options.zoomPlan : nil,
            videoOverlays: videoOverlays,
            cursorPlan: cursorPlan,
            cursorConfig: project.syntheticCursor,
            cameraLayer: .export(project)
        )
        videoComposition.customVideoCompositorClass = MaskedVideoCompositor.self
        videoComposition.instructions = [maskedInstruction]
    }
}
