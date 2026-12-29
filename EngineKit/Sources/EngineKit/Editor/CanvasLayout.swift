//
//  CanvasLayout.swift
//  EngineKit
//
//  Created by Ralphy on 2026-01-19.
//

import Foundation
import CoreGraphics

/// Canvas layout manager for video composition
/// Supports PiP (Picture-in-Picture) and side-by-side layouts
public actor CanvasLayout {
    /// Default layouts for common presets
    public static func defaultLayout(for preset: LayoutPreset) -> Project.Canvas.Layout {
        switch preset {
        case .pip:
            return Project.Canvas.Layout(
                type: preset.rawValue,
                camera: Project.Canvas.Layout.CameraPosition(
                    x: 0.74,
                    y: 0.72,
                    w: 0.22,
                    h: 0.22,
                    cornerRadius: 18
                )
            )

        case .sideBySide:
            return Project.Canvas.Layout(
                type: preset.rawValue,
                camera: Project.Canvas.Layout.CameraPosition(
                    x: 0.51,
                    y: 0.25,
                    w: 0.47,
                    h: 0.5,
                    cornerRadius: 12
                )
            )

        case .fullscreen:
            return Project.Canvas.Layout(
                type: preset.rawValue,
                camera: nil
            )

        case .cinematic:
            return Project.Canvas.Layout(
                type: preset.rawValue,
                camera: Project.Canvas.Layout.CameraPosition(
                    x: 0.5,
                    y: 0.5,
                    w: 0.9,
                    h: 0.6,
                    cornerRadius: 24
                )
            )
        }
    }

    /// Default backgrounds for common types
    public static func defaultBackground(
        for type: BackgroundType,
        fitMode: ImageFitMode = .fill
    ) -> Project.Canvas.Background {
        switch type {
        case .solid:
            return Project.Canvas.Background(
                type: type.rawValue,
                value: "#0B0B0D",
                fitMode: nil
            )

        case .image:
            return Project.Canvas.Background(
                type: type.rawValue,
                value: "", // Empty path - user must provide image
                fitMode: fitMode.rawValue
            )

        case .blur:
            return Project.Canvas.Background(
                type: type.rawValue,
                value: "10", // Blur radius
                fitMode: nil
            )

        case .gradient:
            return Project.Canvas.Background(
                type: type.rawValue,
                value: GradientPreset.midnight.rawValue,
                fitMode: nil
            )
        }
    }

    /// Calculate camera frame for a given layout and canvas size
    public static func calculateCameraFrame(
        layout: Project.Canvas.Layout,
        canvasWidth: Int,
        canvasHeight: Int
    ) -> CGRect? {
        guard let camera = layout.camera else {
            return nil
        }

        let x = CGFloat(camera.x) * CGFloat(canvasWidth)
        let y = CGFloat(camera.y) * CGFloat(canvasHeight)
        let w = CGFloat(camera.w) * CGFloat(canvasWidth)
        let h = CGFloat(camera.h) * CGFloat(canvasHeight)

        return CGRect(x: x, y: y, width: w, height: h)
    }

    /// Calculate screen frame for a given layout and canvas size
    public static func calculateScreenFrame(
        layout: Project.Canvas.Layout,
        canvasWidth: Int,
        canvasHeight: Int
    ) -> CGRect {
        switch layout.type {
        case "pip", "cinematic":
            // Screen fills the entire canvas
            return CGRect(x: 0, y: 0, width: CGFloat(canvasWidth), height: CGFloat(canvasHeight))

        case "side-by-side":
            let canvas = CGSize(width: canvasWidth, height: canvasHeight)
            return layout.screenColumn(in: canvas) ?? CGRect(origin: .zero, size: canvas)

        case "fullscreen":
            // Screen fills the entire canvas (no camera overlay)
            return CGRect(x: 0, y: 0, width: CGFloat(canvasWidth), height: CGFloat(canvasHeight))

        default:
            // Default to full screen
            return CGRect(x: 0, y: 0, width: CGFloat(canvasWidth), height: CGFloat(canvasHeight))
        }
    }
}

