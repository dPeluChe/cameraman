//
//  MaskedVideoCompositor+Pipeline.swift
//  EngineKit
//
//  Composition pipeline of MaskedVideoCompositor: screen, camera, zoom and overlay layers.
//

@preconcurrency import AVFoundation
import AppKit
import CoreImage
import CoreGraphics

extension MaskedVideoCompositor {

    // MARK: - Effects

    /// Apply the instruction's effects for one layer at the current frame time.
    /// No-op when the instruction carries no adjustments for that target.
    func applyAdjustments(
        _ target: Project.AdjustmentTarget,
        to image: CIImage,
        request: AVAsynchronousVideoCompositionRequest,
        instruction: MaskedVideoCompositionInstruction,
        extent: CGRect
    ) -> CIImage {
        guard !instruction.adjustments.isEmpty else { return image }
        return AdjustmentRenderer.apply(
            instruction.adjustments,
            target: target,
            to: image,
            at: request.compositionTime.seconds,
            extent: extent
        )
    }

    // MARK: - Composition Pipeline

    func buildScreenLayer(
        request: AVAsynchronousVideoCompositionRequest,
        instruction: MaskedVideoCompositionInstruction,
        renderSize: CGSize,
        canvasRect: CGRect
    ) -> CIImage {
        if instruction.screenMuted {
            let bg = renderBackground(instruction: instruction, renderSize: renderSize)
            return applyAdjustments(.background, to: bg, request: request, instruction: instruction, extent: canvasRect)
        }

        if let staticContent = instruction.staticContent {
            // Static image/color is the "screen" content for this clip.
            let content = renderStaticContent(staticContent, renderSize: renderSize)
            return applyAdjustments(.screen, to: content, request: request, instruction: instruction, extent: canvasRect)
        }

        guard let screenBuffer = request.sourceFrame(byTrackID: instruction.screenTrackID) else {
            return renderBackground(instruction: instruction, renderSize: renderSize)
        }

        // The static screenTransform was computed for one source resolution, but a
        // merged project's track can switch resolutions mid-timeline (clips from
        // different displays). If this frame doesn't fill the canvas under the
        // static transform, refit it aspect-fit centered.
        let frame = instruction.screenFrame ?? CGRect(origin: .zero, size: renderSize)
        let sourceImage = CIImage(cvPixelBuffer: screenBuffer)
        let staticExtent = sourceImage.extent.applying(instruction.screenTransform)
        let effectiveTransform: CGAffineTransform
        if abs(staticExtent.width - frame.width) < 2 || abs(staticExtent.height - frame.height) < 2 {
            effectiveTransform = instruction.screenTransform
        } else {
            effectiveTransform = Project.Canvas.Layout.fit(sourceImage.extent, into: frame)
        }

        let rawScreen = sourceImage
            .transformed(by: effectiveTransform)
            .cropped(to: canvasRect)

        var background: CIImage
        if instruction.backgroundType == "blur" {
            let blurRadius = Double(instruction.backgroundValue) ?? 10
            background = rawScreen.clampedToExtent()
                .applyingGaussianBlur(sigma: blurRadius)
                .cropped(to: canvasRect)
        } else {
            background = renderBackground(instruction: instruction, renderSize: renderSize)
        }

        var screenImage = rawScreen
        let pad = instruction.padding
        if pad > 0.001 {
            let scale = 1.0 - pad
            let offsetX = frame.midX * pad
            let offsetY = frame.midY * pad
            screenImage = screenImage
                .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                .transformed(by: CGAffineTransform(translationX: offsetX, y: offsetY))
                .cropped(to: canvasRect)
        }

        if instruction.videoCornerRadius > 0 {
            screenImage = applyCornerRadius(to: screenImage, radius: instruction.videoCornerRadius, frame: frame, renderSize: renderSize, padding: pad)
        }

        // Per-layer effects: e.g. sepia the screen while the background goes B&W.
        background = applyAdjustments(.background, to: background, request: request, instruction: instruction, extent: canvasRect)
        screenImage = applyAdjustments(.screen, to: screenImage, request: request, instruction: instruction, extent: canvasRect)

        return screenImage.composited(over: background)
    }

    func compositeCamera(
        over finalImage: CIImage,
        request: AVAsynchronousVideoCompositionRequest,
        instruction: MaskedVideoCompositionInstruction,
        renderSize: CGSize
    ) -> CIImage {
        guard let camTrackID = instruction.cameraTrackID,
              let cameraBuffer = request.sourceFrame(byTrackID: camTrackID),
              let cameraTransform = instruction.cameraTransform else {
            return finalImage
        }

        var result = finalImage
        var rawCamera = CIImage(cvPixelBuffer: cameraBuffer)
        let background = instruction.cameraLayer.background
        let accessories = instruction.cameraLayer.accessories
        if background.settings.isActive || accessories.isActive {
            // Fallback key (software buffers only): the canvas can run faster than the camera, so bucket by 30 fps.
            let fallback = Int((request.compositionTime.seconds * 30).rounded(.down))
            let frameKey = CameraFrame.key(for: cameraBuffer, fallback: fallback)
            let drawnWidth = CGFloat(CVPixelBufferGetWidth(cameraBuffer)) * abs(cameraTransform.a)
            if background.settings.isActive,
               let matte = personSegmenter.mask(for: cameraBuffer, frameKey: frameKey, quality: background.quality.fitting(drawnWidth: drawnWidth)) {
                rawCamera = applyBackground(background.settings, to: rawCamera, matte: matte)
            }
            // After the background, so a hat over a removed background stays visible. Face detection only
            // runs when something needs a face: a logo pinned to the frame does not.
            if accessories.isActive {
                let anchors = accessories.needsFace ? faceTracker.anchors(for: cameraBuffer, frameKey: frameKey) : nil
                rawCamera = AccessoryRenderer.apply(accessories, anchors: anchors, images: instruction.cameraLayer.accessoryImages, to: rawCamera)
            }
        }

        // Same mixed-resolution guard as the screen layer: the static transform
        // was computed for one camera resolution; if this frame lands outside its
        // intended PiP rect (known via cameraRect), refit it aspect-fit centered.
        var effectiveCameraTransform = cameraTransform
        if let normalizedRect = instruction.cameraRect {
            let target = CGRect(
                x: normalizedRect.minX * renderSize.width,
                y: (1.0 - normalizedRect.minY - normalizedRect.height) * renderSize.height,
                width: normalizedRect.width * renderSize.width,
                height: normalizedRect.height * renderSize.height
            )
            let staticExtent = rawCamera.extent.applying(cameraTransform)
            if abs(staticExtent.width - target.width) > 2 && abs(staticExtent.height - target.height) > 2 {
                let extent = rawCamera.extent
                let scale = min(target.width / extent.width, target.height / extent.height)
                effectiveCameraTransform = CGAffineTransform(
                    a: scale, b: 0, c: 0, d: scale,
                    tx: target.minX + (target.width - extent.width * scale) / 2 - extent.minX * scale,
                    ty: target.minY + (target.height - extent.height * scale) / 2 - extent.minY * scale
                )
            }
        }

        var cameraImage = rawCamera.transformed(by: effectiveCameraTransform)
        // Camera-layer effects (e.g. sepia camera) applied before masking so the
        // mask/border frame the filtered image.
        cameraImage = applyAdjustments(.camera, to: cameraImage, request: request, instruction: instruction, extent: cameraImage.extent)
        let camExtent = cameraImage.extent.intersection(CGRect(origin: .zero, size: renderSize))

        if instruction.maskShape != .none && !camExtent.isEmpty {
            let maskedCamera = applyMask(to: cameraImage, shape: instruction.maskShape, rect: camExtent, cornerRadius: instruction.cornerRadius, renderSize: renderSize)
            result = maskedCamera.composited(over: result)
        } else {
            result = cameraImage.cropped(to: CGRect(origin: .zero, size: renderSize)).composited(over: result)
        }

        if instruction.cameraBorderWidth > 0 && !camExtent.isEmpty {
            let borderShape = instruction.maskShape == .none ? PiPMaskShape.roundedRect : instruction.maskShape
            let borderRadius = instruction.maskShape == .none ? CGFloat(0) : instruction.cornerRadius
            let key = "\(borderShape)_\(camExtent)_\(borderRadius)_\(instruction.cameraBorderWidth)_\(instruction.cameraBorderColor)_\(renderSize)"

            cacheLock.lock()
            if key == cachedBorderKey, let cached = cachedBorderImage {
                cacheLock.unlock()
                result = cached.composited(over: result)
            } else {
                cacheLock.unlock()
                let rendered = renderCameraBorder(shape: borderShape, rect: camExtent, cornerRadius: borderRadius, borderWidth: instruction.cameraBorderWidth, borderColor: instruction.cameraBorderColor, renderSize: renderSize)
                cacheLock.lock()
                cachedBorderImage = rendered
                cachedBorderKey = key
                cacheLock.unlock()
                result = rendered.composited(over: result)
            }
        }

        return result
    }

    func applyZoom(
        to image: CIImage,
        request: AVAsynchronousVideoCompositionRequest,
        instruction: MaskedVideoCompositionInstruction,
        renderSize: CGSize
    ) -> CIImage {
        guard let zoomPlan = instruction.zoomPlan else { return image }

        let time = request.compositionTime.seconds
        let zoomLevel = zoomPlan.zoomLevel(at: time)
        guard zoomLevel > 1.001 else { return image }

        let focusPoint = zoomPlan.focusPoint(at: time)
        let canvasRect = CGRect(origin: .zero, size: renderSize)
        let scale = CGFloat(zoomLevel)

        let t = instruction.screenTransform
        let srcW = (t.a > 0) ? renderSize.width / t.a : renderSize.width
        let srcH = (t.d > 0) ? renderSize.height / t.d : renderSize.height
        let rawX = CGFloat(focusPoint.x) * srcW
        // NSEvent Cocoa coords: y=0 at visual BOTTOM (same as CIImage mathematical space).
        // No flip needed — contrast with OverlayRenderer which flips view-space y=0-at-top coords.
        let rawY = CGFloat(focusPoint.y) * srcH
        let frame = instruction.screenFrame
        let focusX = frame.map { $0.minX + CGFloat(focusPoint.x) * $0.width } ?? rawX * t.a + t.tx
        let focusY = frame.map { $0.minY + CGFloat(focusPoint.y) * $0.height } ?? rawY * t.d + t.ty
        let tx = focusX - focusX * scale
        let ty = focusY - focusY * scale

#if DEBUG
        let logKey = Int(time)
        let isNewSecond = cacheLock.withLock {
            defer { lastZoomLogSecond = logKey }
            return logKey != lastZoomLogSecond
        }
        if isNewSecond {
            LogDebug(.preview, "applyZoom t=\(String(format: "%.2f", time)) level=\(String(format: "%.2f", zoomLevel)) rawFocus=(\(String(format: "%.3f", focusPoint.x)),\(String(format: "%.3f", focusPoint.y))) canvasFocus=(\(Int(focusX)),\(Int(focusY))) renderSize=\(Int(renderSize.width))x\(Int(renderSize.height))")
        }
#endif

        return image
            .transformed(by: CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: tx, ty: ty))
            .cropped(to: canvasRect)
    }

    /// Composite imported-video overlay frames (B-roll), aspect-fit centered, honoring
    /// track opacity. Called once under the camera and once above the zoomed scene.
    /// Tracks with no media at this time yield no source frame and are skipped.
    func compositeVideoOverlays(
        over image: CIImage,
        belowCamera: Bool,
        request: AVAsynchronousVideoCompositionRequest,
        instruction: MaskedVideoCompositionInstruction,
        renderSize: CGSize
    ) -> CIImage {
        guard !instruction.videoOverlays.isEmpty else { return image }

        var result = image
        let canvasRect = CGRect(origin: .zero, size: renderSize)
        let time = request.compositionTime.seconds

        for source in instruction.videoOverlays
        where (source.belowCamera && instruction.leavesRoomUnderCamera) == belowCamera {
            // Past a track's last clip, readers keep handing over its last frame.
            guard let window = source.window(at: time), let buffer = request.sourceFrame(byTrackID: source.trackID) else { continue }

            var overlayImage = CIImage(cvPixelBuffer: buffer)
            let extent = overlayImage.extent
            guard extent.width > 0, extent.height > 0 else { continue }

            // Target rect: the active clip's normalized placement (y from top,
            // flipped into CI bottom-up space) or the full canvas.
            let targetRect: CGRect
            if let pos = window.position {
                targetRect = CGRect(
                    x: pos.origin.x * renderSize.width,
                    y: (1.0 - pos.origin.y - pos.height) * renderSize.height,
                    width: pos.width * renderSize.width,
                    height: pos.height * renderSize.height
                )
            } else {
                targetRect = canvasRect
            }

            // Aspect-fit into the target rect, centered
            let scale = min(targetRect.width / extent.width, targetRect.height / extent.height)
            let tx = targetRect.minX + (targetRect.width - extent.width * scale) / 2 - extent.origin.x * scale
            let ty = targetRect.minY + (targetRect.height - extent.height * scale) / 2 - extent.origin.y * scale
            overlayImage = overlayImage
                .transformed(by: CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: tx, ty: ty))
                .cropped(to: canvasRect)

            // Per-clip effects (sepia, B&W, brightness, blur…) on the overlay itself.
            let clipAdjustments = window.adjustments
            if !clipAdjustments.isEmpty {
                overlayImage = AdjustmentRenderer.applyClip(clipAdjustments, to: overlayImage, at: time, extent: canvasRect)
            }

            if source.opacity < 0.999 {
                overlayImage = overlayImage.applyingFilter("CIColorMatrix", parameters: [
                    "inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(source.opacity))
                ])
            }

            result = overlayImage.composited(over: result)
        }

        return result
    }

    func compositeOverlays(
        over image: CIImage,
        request: AVAsynchronousVideoCompositionRequest,
        instruction: MaskedVideoCompositionInstruction,
        renderSize: CGSize
    ) -> CIImage {
        let currentTime = request.compositionTime.seconds
        let activeOverlays = instruction.overlays.filter { currentTime >= $0.start && currentTime <= $0.end }
        guard !activeOverlays.isEmpty else { return image }

        // Pair each active overlay with its computed opacity at this frame.
        // Opacity is quantized to 0.05 buckets in the cache key so the cache
        // invalidates ~20 times per fade (smooth enough, cheap enough).
        let withOpacity: [(OverlayConfig, Double)] = activeOverlays.map { ($0, $0.opacity(at: currentTime)) }
        // Skip rendering entirely if every active overlay is fully transparent.
        guard withOpacity.contains(where: { $0.1 > 0.01 }) else { return image }

        let overlayKey = withOpacity.map { config, opacity in
            let opacityBucket = Int(opacity * 20)  // 0..20
            return "\(config.id)_\(config.type)_\(config.x)_\(config.y)_\(config.scale)_\(config.wraps)_\(config.rotation)_\(config.stroke)_\(config.strokeWidth)_\(config.shadow)_\(config.text ?? "")_\(config.fontSize ?? 0)_\(config.fontColor ?? "")_\(config.bgColor ?? "")_\(config.imagePath ?? "")_\(config.imageOpacity)_\(opacityBucket)"
        }.joined(separator: "|")

        let overlayLayer: CIImage
        cacheLock.lock()
        if overlayKey == cachedOverlayKey, let cached = cachedOverlayImage {
            overlayLayer = cached
            cacheLock.unlock()
        } else {
            cacheLock.unlock()
            let rendered = renderOverlayLayer(withOpacity, currentTime: currentTime, renderSize: renderSize)
            cacheLock.lock()
            cachedOverlayImage = rendered
            cachedOverlayKey = overlayKey
            cacheLock.unlock()
            overlayLayer = rendered
        }

        return overlayLayer.composited(over: image)
    }
}
