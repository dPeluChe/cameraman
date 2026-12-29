//
//  CameraLayerRender.swift
//  EngineKit
//
//  Camera background and layer render settings for the compositor.
//

@preconcurrency import AVFoundation
import AppKit
import CoreImage
import CoreGraphics

// MARK: - Camera background render settings

/// What the compositor needs to draw the camera background: the user's settings plus how hard to
/// work for it. Preview favors speed, export favors edges; going through the two factories means a
/// new build site cannot forget the export quality.
public struct CameraBackgroundRender {
    let settings: Project.CameraBackground
    let quality: PersonSegmenter.Quality

    static let off = CameraBackgroundRender(settings: Project.CameraBackground(), quality: .balanced)
    static func preview(_ settings: Project.CameraBackground) -> Self { .init(settings: settings, quality: .balanced) }
    static func export(_ settings: Project.CameraBackground) -> Self { .init(settings: settings, quality: .accurate) }
}

/// Everything the compositor draws on the camera layer beyond the picture itself. One value per
/// instruction, so the next camera effect is a field here and not a parameter at every build site.
public struct CameraLayerRender {
    let background: CameraBackgroundRender
    let accessories: Project.CameraAccessories
    /// Custom accessory id to its file on disk (their stored paths are relative to the project).
    let accessoryImages: [UUID: URL]

    static let off = CameraLayerRender(background: .off, accessories: Project.CameraAccessories(), accessoryImages: [:])

    static func preview(_ project: Project, projectDirectory: URL?) -> Self {
        .init(background: .preview(project.cameraBackground), accessories: project.cameraAccessories,
              accessoryImages: images(of: project.cameraAccessories, in: projectDirectory))
    }

    /// Export resolves the accessory paths up front (`Project.resolvingAccessoryPaths`), so no directory here.
    static func export(_ project: Project, projectDirectory: URL? = nil) -> Self {
        .init(background: .export(project.cameraBackground), accessories: project.cameraAccessories,
              accessoryImages: images(of: project.cameraAccessories, in: projectDirectory))
    }

    private static func images(of accessories: Project.CameraAccessories, in directory: URL?) -> [UUID: URL] {
        var urls: [UUID: URL] = [:]
        for item in accessories.custom {
            if item.assetPath.hasPrefix("/") {
                urls[item.id] = URL(fileURLWithPath: item.assetPath)
            } else if let directory {
                urls[item.id] = directory.appendingPathComponent(item.assetPath)
            }
        }
        return urls
    }
}
