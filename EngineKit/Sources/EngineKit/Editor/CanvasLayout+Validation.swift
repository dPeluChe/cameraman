//
//  CanvasLayout+Validation.swift
//  EngineKit
//

import Foundation
import CoreGraphics

extension CanvasLayout {
    /// Validate layout configuration
    /// Edge-snapped cameras sum to 1.0000000000000002; only real overflow is rejected.
    private static let edgeTolerance = 1e-6

    public static func validateLayout(_ layout: Project.Canvas.Layout, hasCamera: Bool) throws {
        // Validate layout type
        guard LayoutPreset(rawValue: layout.type) != nil else {
            throw LayoutError.invalidLayoutPreset(layout.type)
        }

        // Validate camera position if present
        if let camera = layout.camera {
            // Check if camera position is within valid bounds (0-1)
            guard camera.x >= 0 && camera.x <= 1 else {
                throw LayoutError.invalidCameraPosition("x must be between 0 and 1, got \(camera.x)")
            }
            guard camera.y >= 0 && camera.y <= 1 else {
                throw LayoutError.invalidCameraPosition("y must be between 0 and 1, got \(camera.y)")
            }
            guard camera.w > 0 && camera.w <= 1 else {
                throw LayoutError.invalidCameraPosition("w must be between 0 and 1, got \(camera.w)")
            }
            guard camera.h > 0 && camera.h <= 1 else {
                throw LayoutError.invalidCameraPosition("h must be between 0 and 1, got \(camera.h)")
            }
            guard camera.cornerRadius >= 0 else {
                throw LayoutError.invalidCameraPosition("cornerRadius must be non-negative, got \(camera.cornerRadius)")
            }

            // Check if camera frame stays within bounds
            let maxX = camera.x + camera.w
            let maxY = camera.y + camera.h
            guard maxX <= 1.0 + Self.edgeTolerance else {
                throw LayoutError.invalidCameraPosition("camera frame exceeds canvas width (x + w = \(maxX))")
            }
            guard maxY <= 1.0 + Self.edgeTolerance else {
                throw LayoutError.invalidCameraPosition("camera frame exceeds canvas height (y + h = \(maxY))")
            }
        }

        // Validate that layouts requiring camera have camera position
        if layout.type == LayoutPreset.pip.rawValue ||
           layout.type == LayoutPreset.sideBySide.rawValue ||
           layout.type == LayoutPreset.cinematic.rawValue {
            if layout.camera == nil && hasCamera {
                throw LayoutError.invalidCameraPosition("layout '\(layout.type)' requires camera position")
            }
        }
    }

    /// Validate background configuration
    public static func validateBackground(_ background: Project.Canvas.Background) throws {
        guard BackgroundType(rawValue: background.type) != nil else {
            throw LayoutError.invalidBackgroundValue(background.type)
        }

        switch background.type {
        case "solid":
            // Validate hex color format (#RRGGBB or #RRGGBBAA)
            let hexPattern = #"^#[0-9A-Fa-f]{6}([0-9A-Fa-f]{2})?$"#
            let isValid = background.value.range(of: hexPattern, options: .regularExpression) != nil
            if !isValid {
                throw LayoutError.invalidBackgroundValue("Invalid hex color format: \(background.value). Expected #RRGGBB or #RRGGBBAA")
            }

        case "image":
            // Validate fit mode if provided
            if let fitMode = background.fitMode {
                guard ImageFitMode(rawValue: fitMode) != nil else {
                    throw LayoutError.invalidBackgroundValue("Invalid fit mode: \(fitMode). Expected 'fit' or 'fill'")
                }
            }
            // Image path can be empty (user hasn't selected one yet)

        case "blur":
            // Validate blur radius is a valid number
            if let blurRadius = Double(background.value) {
                if blurRadius < 0 || blurRadius > 100 {
                    throw LayoutError.invalidBackgroundValue("Blur radius must be between 0 and 100, got \(blurRadius)")
                }
            } else {
                throw LayoutError.invalidBackgroundValue("Invalid blur radius: \(background.value)")
            }

        default:
            throw LayoutError.invalidBackgroundValue("Unknown background type: \(background.type)")
        }
    }

    /// Validate format configuration
    public static func validateFormat(_ format: Project.Canvas.Format) throws {
        guard AspectRatio(rawValue: format.aspect) != nil else {
            throw LayoutError.invalidAspectRatio(format.aspect)
        }

        guard format.w > 0 else {
            throw LayoutError.invalidAspectRatio("Width must be positive, got \(format.w)")
        }

        guard format.h > 0 else {
            throw LayoutError.invalidAspectRatio("Height must be positive, got \(format.h)")
        }

        // Validate aspect ratio matches dimensions
        let expectedRatio = Double(format.w) / Double(format.h)
        let actualRatio: Double

        switch format.aspect {
        case "16:9":
            actualRatio = 16.0 / 9.0
        case "9:16":
            actualRatio = 9.0 / 16.0
        case "1:1":
            actualRatio = 1.0
        case "4:3":
            actualRatio = 4.0 / 3.0
        default:
            actualRatio = expectedRatio
        }

        let tolerance = 0.01
        if abs(expectedRatio - actualRatio) > tolerance {
            throw LayoutError.invalidAspectRatio("Dimensions \(format.w)x\(format.h) don't match aspect ratio \(format.aspect)")
        }
    }
}
