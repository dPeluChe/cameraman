//
//  OverlayRenderer.swift
//  EngineKit
//
//  Overlay shape rendering for MaskedVideoCompositor.
//  Renders arrows, rectangles, lines, and text overlays into CIImage layers.
//

import CoreImage
import CoreGraphics
import CoreText

extension MaskedVideoCompositor {

    /// Render overlay shapes to a transparent CIImage layer (cacheable)
    func renderOverlayLayer(_ overlays: [(OverlayConfig, Double)], currentTime: TimeInterval, renderSize: CGSize) -> CIImage {
        let clearImage = CIImage(color: .clear).cropped(to: CGRect(origin: .zero, size: renderSize))
        guard let ctx = createBGRAContext(size: renderSize) else { return clearImage }

        ctx.clear(CGRect(origin: .zero, size: renderSize))

        for (overlay, opacity) in overlays {
            renderOverlay(overlay, opacity: opacity, currentTime: currentTime, in: ctx, renderSize: renderSize)
        }

        guard let cgImage = ctx.makeImage() else { return clearImage }
        return CIImage(cgImage: cgImage)
    }

    private func renderOverlay(_ overlay: OverlayConfig, opacity: Double, currentTime: TimeInterval, in ctx: CGContext, renderSize: CGSize) {
        guard opacity > 0.01 else { return }
        let overlayType = Project.Overlay.OverlayType(rawValue: overlay.type) ?? .rect
        let baseSize = OverlayBaseSize.size(for: overlayType, canvasSize: renderSize)

        // Point sizes are for a canvas 1080 on its short side, so preview, 1080p and 4K look the same.
        let unit = min(renderSize.width, renderSize.height) / 1080

        let scaledW = baseSize.width * overlay.scale
        let scaledH = baseSize.height * overlay.scale
        let center = OverlayCanvasGeometry.renderPoint(x: overlay.x, y: overlay.y, in: renderSize)

        ctx.saveGState()
        ctx.setAlpha(CGFloat(opacity))
        ctx.translateBy(x: center.x, y: center.y)
        ctx.rotate(by: overlay.rotation * .pi / 180.0)

        if overlay.shadow {
            ctx.setShadow(offset: CGSize(width: 4 * unit, height: 4 * unit), blur: 8 * unit, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.5))
        }

        let color = cgColor(from: overlay.stroke)
        ctx.setStrokeColor(color)
        let strokeWidth = overlay.strokeWidth * unit
        ctx.setLineWidth(strokeWidth)
        let size = CGSize(width: scaledW, height: scaledH)

        switch overlayType {
        case .arrow:
            renderArrowShape(in: ctx, size: size, color: color, strokeWidth: strokeWidth)
        case .rect:
            renderRectShape(in: ctx, size: size, color: color, strokeWidth: strokeWidth, bgColor: overlay.bgColor)
        case .line:
            renderLineShape(in: ctx, size: size, color: color, strokeWidth: strokeWidth)
        case .text where overlay.wraps:
            renderWrappedText(overlay, unit: unit, width: scaledW, center: center, in: ctx, renderSize: renderSize)
        case .text:
            renderTextShape(in: ctx, size: size, text: overlay.text ?? "Text", fontSize: (overlay.fontSize ?? 24) * unit, fontColor: overlay.fontColor ?? "#FFFFFF", bgColor: overlay.bgColor)
        case .image:
            if let path = overlay.imagePath {
                let elapsed = currentTime - overlay.start
                renderImageOverlay(path: path, elapsed: elapsed, opacityMultiplier: overlay.imageOpacity, in: ctx, size: size)
            }
        }

        ctx.restoreGState()
    }

    private func renderArrowShape(in ctx: CGContext, size: CGSize, color: CGColor, strokeWidth: Double) {
        let path = CGMutablePath()
        let shaftW = size.width * 0.7
        let shaftH = size.height * 0.2
        let headH = size.height * 0.8

        path.move(to: CGPoint(x: -size.width / 2, y: -shaftH / 2))
        path.addLine(to: CGPoint(x: shaftW / 2, y: -shaftH / 2))
        path.addLine(to: CGPoint(x: shaftW / 2, y: -headH / 2))
        path.addLine(to: CGPoint(x: size.width / 2, y: 0))
        path.addLine(to: CGPoint(x: shaftW / 2, y: headH / 2))
        path.addLine(to: CGPoint(x: shaftW / 2, y: shaftH / 2))
        path.addLine(to: CGPoint(x: -size.width / 2, y: shaftH / 2))
        path.closeSubpath()

        ctx.setFillColor(color)
        ctx.addPath(path)
        ctx.fillPath()
    }

    private func renderRectShape(in ctx: CGContext, size: CGSize, color: CGColor, strokeWidth: Double, bgColor: String?) {
        let rect = CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height)
        let radius: CGFloat = 10

        if let bg = bgColor {
            ctx.setFillColor(cgColor(from: bg))
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
            ctx.fillPath()
        }

        ctx.setStrokeColor(color)
        ctx.setLineWidth(strokeWidth)
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        ctx.strokePath()
    }

    private func renderLineShape(in ctx: CGContext, size: CGSize, color: CGColor, strokeWidth: Double) {
        ctx.setStrokeColor(color)
        ctx.setLineWidth(strokeWidth)
        ctx.move(to: CGPoint(x: -size.width / 2, y: 0))
        ctx.addLine(to: CGPoint(x: size.width / 2, y: 0))
        ctx.strokePath()
    }

    private func renderTextShape(in ctx: CGContext, size: CGSize, text: String, fontSize: Double, fontColor: String, bgColor: String?) {
        // Draw directly into ctx (bottom-left origin, like the arrow/rect shapes
        // that render correctly). The previous offscreen + scaleY:-1 text matrix
        // assumed a flipped context, so the text landed off-canvas — the box
        // showed but the caption text never did.
        let font = CTFontCreateWithName("Helvetica" as CFString, fontSize, nil)
        let color = cgColor(from: fontColor)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color
        ]
        let attrString = NSAttributedString(string: text, attributes: attributes)
        let line = CTLineCreateWithAttributedString(attrString)
        let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)

        // Background hugs the text (with padding) rather than the full overlay
        // box, so the caption pill matches the line width.
        if let bg = bgColor {
            let padX = fontSize * 0.45
            let padY = fontSize * 0.28
            let boxW = bounds.width + padX * 2
            let boxH = bounds.height + padY * 2
            let boxRect = CGRect(x: -boxW / 2, y: -boxH / 2, width: boxW, height: boxH)
            ctx.setFillColor(cgColor(from: bg))
            ctx.addPath(CGPath(roundedRect: boxRect, cornerWidth: padY, cornerHeight: padY, transform: nil))
            ctx.fillPath()
        }

        ctx.saveGState()
        ctx.textMatrix = .identity
        // Center the line on the overlay's origin (ctx is already translated there).
        ctx.textPosition = CGPoint(
            x: -bounds.width / 2 - bounds.minX,
            y: -bounds.height / 2 - bounds.minY
        )
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    /// Subtitles: centered lines inside `width`, kept whole inside the canvas.
    private func renderWrappedText(_ overlay: OverlayConfig, unit: CGFloat, width: CGFloat, center: CGPoint, in ctx: CGContext, renderSize: CGSize) {
        let fontSize = CGFloat(overlay.fontSize ?? 24) * unit
        var alignment = CTTextAlignment.center
        let paragraph = withUnsafePointer(to: &alignment) { pointer in
            var setting = CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size, value: pointer)
            return CTParagraphStyleCreate(&setting, 1)
        }
        let text = NSAttributedString(string: overlay.text ?? "", attributes: [
            .font: CTFontCreateWithName("Helvetica" as CFString, fontSize, nil),
            .foregroundColor: cgColor(from: overlay.fontColor ?? "#FFFFFF"),
            NSAttributedString.Key(kCTParagraphStyleAttributeName as String): paragraph
        ])
        let setter = CTFramesetterCreateWithAttributedString(text)
        let limit = CGSize(width: min(width, renderSize.width * 0.96), height: .greatestFiniteMagnitude)
        let fitted = CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRange(), nil, limit, nil)
        let size = CGSize(width: ceil(fitted.width) + 1, height: ceil(fitted.height) + 1)

        let pad = CGSize(width: fontSize * 0.45, height: fontSize * 0.28)
        let reach = size.height / 2 + pad.height
        let margin = renderSize.height * 0.02
        let y = max(reach + margin, min(renderSize.height - reach - margin, center.y)) - center.y

        if let bg = overlay.bgColor {
            let box = CGRect(x: -size.width / 2, y: y - size.height / 2, width: size.width, height: size.height)
                .insetBy(dx: -pad.width, dy: -pad.height)
            ctx.setFillColor(cgColor(from: bg))
            ctx.addPath(CGPath(roundedRect: box, cornerWidth: pad.height, cornerHeight: pad.height, transform: nil))
            ctx.fillPath()
        }
        ctx.textMatrix = .identity
        let area = CGPath(rect: CGRect(x: -size.width / 2, y: y - size.height / 2, width: size.width, height: size.height), transform: nil)
        CTFrameDraw(CTFramesetterCreateFrame(setter, CFRange(), area, nil), ctx)
    }
}
