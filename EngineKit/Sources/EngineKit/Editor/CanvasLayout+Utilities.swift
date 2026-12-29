//
//  CanvasLayout+Utilities.swift
//  EngineKit
//

import Foundation
import CoreGraphics

extension CanvasLayout {
    /// Create a format for a given aspect ratio
    public static func createFormat(for aspectRatio: AspectRatio, baseWidth: Int = 1920) -> Project.Canvas.Format {
        let width: Int
        let height: Int

        switch aspectRatio {
        case .landscape16_9:
            width = baseWidth
            height = aspectRatio.height(for: baseWidth)

        case .portrait9_16:
            width = aspectRatio.width(for: 1080)
            height = 3402

        case .square1_1:
            width = 1080
            height = 1080

        case .landscape4_3:
            width = 1440
            height = 1080
        }

        return Project.Canvas.Format(
            aspect: aspectRatio.rawValue,
            w: width,
            h: height
        )
    }

    /// Create a solid color background
    public static func createSolidBackground(hexColor: String) -> Project.Canvas.Background {
        return Project.Canvas.Background(
            type: BackgroundType.solid.rawValue,
            value: hexColor,
            fitMode: nil
        )
    }

    /// Create an image background with specified fit mode
    public static func createImageBackground(
        imagePath: String,
        fitMode: ImageFitMode = .fill
    ) -> Project.Canvas.Background {
        return Project.Canvas.Background(
            type: BackgroundType.image.rawValue,
            value: imagePath,
            fitMode: fitMode.rawValue
        )
    }

    /// Create a blurred screen background
    public static func createBlurBackground(radius: Int = 10) -> Project.Canvas.Background {
        return Project.Canvas.Background(
            type: BackgroundType.blur.rawValue,
            value: String(radius),
            fitMode: nil
        )
    }

    /// Create a gradient background from a preset
    public static func createGradientBackground(preset: GradientPreset) -> Project.Canvas.Background {
        return Project.Canvas.Background(
            type: BackgroundType.gradient.rawValue,
            value: preset.rawValue,
            fitMode: nil
        )
    }

    /// Calculate image frame for background with fit/fill mode
    /// Returns the frame where the background image should be drawn
    public static func calculateImageFrame(
        imageSize: CGSize,
        canvasSize: CGSize,
        fitMode: ImageFitMode
    ) -> CGRect {
        let imageAspect = imageSize.width / imageSize.height
        let canvasAspect = canvasSize.width / canvasSize.height

        var frame: CGRect

        switch fitMode {
        case .fit:
            // Contain: fit entire image within canvas
            if imageAspect > canvasAspect {
                // Image is wider than canvas - fit to width
                let width = canvasSize.width
                let height = width / imageAspect
                let x = CGFloat(0)
                let y = (canvasSize.height - height) / 2
                frame = CGRect(x: x, y: y, width: width, height: height)
            } else {
                // Image is taller than canvas - fit to height
                let height = canvasSize.height
                let width = height * imageAspect
                let x = (canvasSize.width - width) / 2
                let y = CGFloat(0)
                frame = CGRect(x: x, y: y, width: width, height: height)
            }

        case .fill:
            // Cover: fill entire canvas with image (may crop)
            if imageAspect > canvasAspect {
                // Image is wider than canvas - fit to height
                let height = canvasSize.height
                let width = height * imageAspect
                let x = (canvasSize.width - width) / 2
                let y = CGFloat(0)
                frame = CGRect(x: x, y: y, width: width, height: height)
            } else {
                // Image is taller than canvas - fit to width
                let width = canvasSize.width
                let height = width / imageAspect
                let x = CGFloat(0)
                let y = (canvasSize.height - height) / 2
                frame = CGRect(x: x, y: y, width: width, height: height)
            }
        }

        return frame
    }

    /// Parse hex color to RGB components
    /// Supports #RRGGBB and #RRGGBBAA formats
    public static func parseHexColor(_ hex: String) -> (r: Int, g: Int, b: Int, a: Int)? {
        // Remove # prefix if present
        let cleanHex = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex

        // Validate hex format
        let hexPattern = #"^[0-9A-Fa-f]{6}([0-9A-Fa-f]{2})?$"#
        guard cleanHex.range(of: hexPattern, options: .regularExpression) != nil else {
            return nil
        }

        // Parse components
        var r: Int = 0
        var g: Int = 0
        var b: Int = 0
        var a: Int = 255

        let index = cleanHex.startIndex

        r = Int(cleanHex[index..<cleanHex.index(index, offsetBy: 2)], radix: 16) ?? 0
        g = Int(cleanHex[cleanHex.index(index, offsetBy: 2)..<cleanHex.index(index, offsetBy: 4)], radix: 16) ?? 0
        b = Int(cleanHex[cleanHex.index(index, offsetBy: 4)..<cleanHex.index(index, offsetBy: 6)], radix: 16) ?? 0

        if cleanHex.count == 8 {
            a = Int(cleanHex[cleanHex.index(index, offsetBy: 6)..<cleanHex.index(index, offsetBy: 8)], radix: 16) ?? 255
        }

        return (r, g, b, a)
    }

    /// Get recommended layout presets for a given aspect ratio
    public static func recommendedLayouts(for aspectRatio: AspectRatio) -> [LayoutPreset] {
        switch aspectRatio {
        case .landscape16_9:
            return [.pip, .sideBySide, .fullscreen, .cinematic]

        case .portrait9_16:
            return [.pip, .fullscreen] // Side-by-side doesn't work well in portrait

        case .square1_1:
            return [.pip, .sideBySide, .fullscreen]

        case .landscape4_3:
            return [.pip, .sideBySide, .fullscreen]
        }
    }

    /// Check if a layout preset is compatible with an aspect ratio
    public static func isLayoutCompatible(
        layout: LayoutPreset,
        aspectRatio: AspectRatio
    ) -> Bool {
        switch (layout, aspectRatio) {
        case (.sideBySide, .portrait9_16):
            return false // Side-by-side doesn't work well in portrait

        default:
            return true
        }
    }

    /// Adjust camera position for different aspect ratios
    /// This helps maintain visual consistency when switching formats
    public static func adjustCameraPosition(
        _ camera: Project.Canvas.Layout.CameraPosition,
        from sourceRatio: AspectRatio,
        to targetRatio: AspectRatio
    ) -> Project.Canvas.Layout.CameraPosition {
        // For most cases, keep relative position the same
        // But may need adjustments for extreme aspect ratio changes

        // If going from landscape to portrait, move camera to bottom center
        if sourceRatio == .landscape16_9 && targetRatio == .portrait9_16 {
            return Project.Canvas.Layout.CameraPosition(
                x: 0.5 - (camera.w / 2), // Center horizontally
                y: 0.75, // Move to bottom
                w: min(camera.w, 0.6), // Limit width in portrait
                h: camera.h,
                cornerRadius: camera.cornerRadius
            )
        }

        // If going from portrait to landscape, restore to corner
        if sourceRatio == .portrait9_16 && targetRatio == .landscape16_9 {
            return Project.Canvas.Layout.CameraPosition(
                x: 0.74,
                y: 0.72,
                w: 0.22,
                h: 0.22,
                cornerRadius: camera.cornerRadius
            )
        }

        // Default: keep original position
        return camera
    }
}
