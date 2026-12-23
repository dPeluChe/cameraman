//
//  ExportOverlayRenderer.swift
//  EngineKit
//
//  Image item burn-in for video export, and the watermark badge.
//  Extracted from ExportCaptionRenderer.swift.
//

import Foundation
import AVFoundation
import CoreGraphics
import AppKit
import ImageIO

extension ExportEngine {

    // MARK: - Image Items

    func buildImageLayer(
        item: Project.MediaItem,
        renderer: ImageOverlayRenderer,
        renderSize: CoreFoundation.CGSize,
        compositionDuration: CMTime
    ) -> CALayer? {
        guard let projectDir = renderer.projectDirectory else { return nil }

        let imageURL = projectDir.appendingPathComponent(item.path)
        guard let source = CGImageSourceCreateWithURL(imageURL as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            logger.warning("Failed to load image: \(item.path)")
            return nil
        }

        let position = item.position ?? .defaultOverlay
        let x = CGFloat(position.x) * renderSize.width
        let y = (1.0 - CGFloat(position.y) - CGFloat(position.h)) * renderSize.height
        let w = CGFloat(position.w) * renderSize.width
        let h = CGFloat(position.h) * renderSize.height

        let imageLayer = CALayer()
        imageLayer.contents = cgImage
        imageLayer.frame = CoreFoundation.CGRect(x: x, y: y, width: w, height: h)
        imageLayer.opacity = Float(item.opacity)

        let startTime = CMTime(seconds: item.timelineIn, preferredTimescale: 600)
        let endTime = CMTime(seconds: item.timelineOut, preferredTimescale: 600)

        let fadeIn = CABasicAnimation(keyPath: "opacity")
        fadeIn.fromValue = 0.0
        fadeIn.toValue = Float(item.opacity)
        fadeIn.duration = 0.2
        fadeIn.beginTime = startTime.seconds
        fadeIn.isRemovedOnCompletion = false
        fadeIn.fillMode = .forwards

        let hold = CABasicAnimation(keyPath: "opacity")
        hold.fromValue = Float(item.opacity)
        hold.toValue = Float(item.opacity)
        hold.beginTime = startTime.seconds + 0.2
        hold.duration = max(0, item.duration - 0.4)
        hold.isRemovedOnCompletion = false
        hold.fillMode = .forwards

        let fadeOut = CABasicAnimation(keyPath: "opacity")
        fadeOut.fromValue = Float(item.opacity)
        fadeOut.toValue = 0.0
        fadeOut.duration = 0.2
        fadeOut.beginTime = max(startTime.seconds + 0.2, endTime.seconds - 0.2)
        fadeOut.isRemovedOnCompletion = false
        fadeOut.fillMode = .forwards

        let group = CAAnimationGroup()
        group.animations = [fadeIn, hold, fadeOut]
        group.duration = compositionDuration.seconds
        group.isRemovedOnCompletion = false
        group.fillMode = .both
        group.beginTime = AVCoreAnimationBeginTimeAtZero

        imageLayer.add(group, forKey: "image_\(item.id.uuidString)")

        return imageLayer
    }

    // MARK: - Combined Overlay Layer

    /// Create a combined animation tool with the legacy captions and image items. Overlays, subtitles and the watermark are the compositor's.
    func createCombinedOverlayLayer(
        for project: Project,
        projectId: ProjectId,
        renderSize: CoreFoundation.CGSize,
        compositionDuration: CMTime,
        burnCaptions: Bool
    ) async throws -> AVVideoCompositionCoreAnimationTool? {
        let hasCaptions = burnCaptions && project.captions != nil
        let hasImageOverlays = !project.mediaItems.filter { $0.type == .image }.isEmpty

        guard hasCaptions || hasImageOverlays else {
            return nil
        }

        let parentLayer = CALayer()
        parentLayer.frame = CoreFoundation.CGRect(origin: .zero, size: renderSize)

        let videoLayer = CALayer()
        videoLayer.frame = CoreFoundation.CGRect(origin: .zero, size: renderSize)
        parentLayer.addSublayer(videoLayer)

        if hasCaptions, let captionsConfig = project.captions {
            let projectDirectory = getProjectDirectory(for: projectId)
            let captionPath = projectDirectory.appendingPathComponent(captionsConfig.srtPath)

            if fileManager.fileExists(atPath: captionPath.path) {
                let captionsManager = CaptionsManager()
                try? await captionsManager.loadCaptions(from: captionPath.path)
                let captions = await captionsManager.getAllCaptions()
                let style = await captionsManager.getStyle()
                let fontSize = style.fontSize * CGFloat(renderSize.height)
                let font = NSFont(name: style.fontFamily, size: fontSize) ?? NSFont.systemFont(ofSize: fontSize)
                let yPos = (1.0 - style.verticalPosition) * CGFloat(renderSize.height) - fontSize
                let maxLineWidth = style.maxLineWidth * CGFloat(renderSize.width)

                let captionLayer = CALayer()
                captionLayer.frame = CoreFoundation.CGRect(origin: .zero, size: renderSize)
                parentLayer.addSublayer(captionLayer)

                for caption in captions {
                    let textLayer = buildCaptionTextLayer(
                        caption: caption, style: style, font: font, fontSize: fontSize,
                        yPos: yPos, maxLineWidth: maxLineWidth, renderSize: renderSize,
                        compositionDuration: compositionDuration
                    )
                    captionLayer.addSublayer(textLayer)
                }
            }
        }

        if hasImageOverlays {
            let projectDirectory = getProjectDirectory(for: projectId)
            let renderer = ImageOverlayRenderer(projectDirectory: projectDirectory)
            let imageItems = project.mediaItems.filter { $0.type == .image }

            let imageLayer = CALayer()
            imageLayer.frame = CoreFoundation.CGRect(origin: .zero, size: renderSize)
            parentLayer.addSublayer(imageLayer)

            for item in imageItems {
                guard let layer = buildImageLayer(
                    item: item, renderer: renderer, renderSize: renderSize,
                    compositionDuration: compositionDuration
                ) else { continue }
                imageLayer.addSublayer(layer)
            }
        }

        let animationTool = AVVideoCompositionCoreAnimationTool(
            postProcessingAsVideoLayer: videoLayer,
            in: parentLayer
        )

        logger.debug("Combined overlay layer created (captions: \(hasCaptions), images: \(hasImageOverlays))")
        return animationTool
    }

    /// The badge as one still for the compositor to draw on every frame.
    func cameramanWatermarkImage(renderSize: CGSize, onLeft: Bool) async -> CIImage? {
        let badge = await buildCameramanWatermarkLayer(renderSize: renderSize, onLeft: onLeft)
        guard let context = CGContext(
            data: nil, width: Int(renderSize.width), height: Int(renderSize.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: MaskedVideoCompositor.sharedRenderColorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        let canvas = CALayer()
        canvas.frame = CGRect(origin: .zero, size: renderSize)
        canvas.addSublayer(badge)
        canvas.render(in: context)
        return context.makeImage().map { CIImage(cgImage: $0).cropped(to: badge.frame) }
    }

    func buildCameramanWatermarkLayer(renderSize: CGSize, onLeft: Bool = false) async -> CALayer {
        let scale = max(0.65, min(2.0, renderSize.height / 1080))
        let padding = 12 * scale
        let iconSize = 44 * scale
        let fontSize = 20 * scale
        let address = "github.com/dPeluChe/cameraman"
        let font = NSFont.systemFont(ofSize: fontSize, weight: .medium)
        let textWidth = ceil((address as NSString).size(withAttributes: [.font: font]).width) + 4
        let width = min(renderSize.width * 0.62, iconSize + textWidth + padding * 3)
        let height = iconSize + padding * 2
        let margin = max(18, renderSize.height * 0.03)

        let badge = CALayer()
        badge.name = "cameraman-watermark"
        badge.frame = CGRect(
            x: onLeft ? margin : max(margin, renderSize.width - width - margin),
            y: margin,
            width: width,
            height: height
        )
        badge.backgroundColor = NSColor.black.withAlphaComponent(0.62).cgColor
        badge.cornerRadius = height * 0.24
        badge.opacity = 0.82

        let icon = CALayer()
        icon.name = "cameraman-watermark-icon"
        icon.frame = CGRect(x: padding, y: padding, width: iconSize, height: iconSize)
        icon.contentsGravity = .resizeAspect
        icon.cornerRadius = iconSize * 0.18
        icon.masksToBounds = true
        icon.contents = await MainActor.run { () -> CGImage? in
            guard let image = NSApplication.shared.applicationIconImage else { return nil }
            var rect = CGRect(origin: .zero, size: image.size)
            return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
        }
        badge.addSublayer(icon)

        let label = CATextLayer()
        label.name = "cameraman-watermark-url"
        label.string = address
        label.font = font
        label.fontSize = fontSize
        label.foregroundColor = NSColor.white.cgColor
        label.alignmentMode = .left
        label.contentsScale = 2
        label.truncationMode = .end
        label.frame = CGRect(
            x: padding * 2 + iconSize,
            y: (height - fontSize * 1.25) / 2,
            width: max(1, width - iconSize - padding * 3),
            height: fontSize * 1.25
        )
        badge.addSublayer(label)

        return badge
    }
}
