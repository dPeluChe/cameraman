//
//  OverlayConfig.swift
//  EngineKit
//
//  Serializable overlay config passed to MaskedVideoCompositor.
//

@preconcurrency import AVFoundation
import AppKit
import CoreImage
import CoreGraphics

// MARK: - Overlay config (serializable for instruction)

/// Lightweight serializable overlay config passed to the compositor
public struct OverlayConfig: Codable, Sendable {
    public let id: String
    public let type: String
    public let start: TimeInterval
    public let end: TimeInterval
    public let x: Double
    public let y: Double
    public let scale: Double
    public let rotation: Double
    public let stroke: String
    public let strokeWidth: Double
    public let shadow: Bool
    public let text: String?
    public let fontSize: Double?
    public let fontColor: String?
    public let bgColor: String?
    public let animationType: String?
    public let fadeInDuration: TimeInterval
    public let fadeOutDuration: TimeInterval
    /// Resolved absolute path to image asset (only set when type == .image).
    /// Compositor needs an absolute path because it has no access to the
    /// project directory at render time.
    public let imagePath: String?
    public let imageOpacity: Double
    /// Breaks into lines inside the overlay's width (subtitles).
    public let wraps: Bool

    public init(overlay: Project.Overlay, wraps: Bool = false) {
        self.wraps = wraps
        self.id = overlay.id.uuidString
        self.type = overlay.type.rawValue
        self.start = overlay.start
        self.end = overlay.end
        self.x = overlay.transform.x
        self.y = overlay.transform.y
        self.scale = overlay.transform.scale
        self.rotation = overlay.transform.rotation
        self.stroke = overlay.style.stroke
        self.strokeWidth = overlay.style.strokeWidth
        self.shadow = overlay.style.shadow
        self.text = overlay.style.text
        self.fontSize = overlay.style.size
        self.fontColor = overlay.style.color
        self.bgColor = overlay.style.bg
        self.animationType = overlay.animation?.type.rawValue
        self.fadeInDuration = overlay.animation?.fadeInDuration ?? 0
        self.fadeOutDuration = overlay.animation?.fadeOutDuration ?? 0
        self.imagePath = overlay.style.imagePath
        self.imageOpacity = overlay.style.imageOpacity ?? 1.0
    }

    /// Compute the overlay's opacity at a given composition time. Honors the
    /// animation type (fadeIn / fadeOut / fadeInOut). Returns 0 outside the
    /// overlay's window. Pure function — safe to call per-frame.
    public func opacity(at time: TimeInterval) -> Double {
        guard time >= start && time <= end else { return 0 }
        guard let typeRaw = animationType,
              let type = Project.Overlay.Animation.AnimationType(rawValue: typeRaw),
              type != .none else { return 1 }

        let duration = end - start
        let localTime = time - start

        switch type {
        case .none:
            return 1
        case .fadeIn:
            guard fadeInDuration > 0 else { return 1 }
            return min(1, localTime / fadeInDuration)
        case .fadeOut:
            guard fadeOutDuration > 0 else { return 1 }
            let fadeStart = duration - fadeOutDuration
            if localTime < fadeStart { return 1 }
            return max(0, 1 - (localTime - fadeStart) / fadeOutDuration)
        case .fadeInOut:
            var alpha = 1.0
            if fadeInDuration > 0, localTime < fadeInDuration {
                alpha = localTime / fadeInDuration
            }
            if fadeOutDuration > 0 {
                let fadeStart = duration - fadeOutDuration
                if localTime > fadeStart {
                    alpha = min(alpha, max(0, 1 - (localTime - fadeStart) / fadeOutDuration))
                }
            }
            return alpha
        case .drawOn:
            // drawOn is animated geometrically, not via opacity — full visible
            return 1
        }
    }
}
