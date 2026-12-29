//
//  ZoomSectionController.swift
//  EngineKit
//
//  Created by Ralphy on 2026-01-19.
//

import Foundation

/// ZoomSectionController manages per-section zoom settings for timeline segments
/// Provides APIs to get/set zoom configuration for specific sections (Épica I, Task 4)
public actor ZoomSectionController {
    // MARK: - Types

    /// Errors that can occur during zoom section management
    public enum ZoomSectionError: LocalizedError {
        case segmentNotFound(String)
        case invalidConfiguration(String)
        case projectNotLoaded

        public var errorDescription: String? {
            switch self {
            case .segmentNotFound(let id):
                return "Segment not found: \(id)"
            case .invalidConfiguration(let message):
                return "Invalid zoom configuration: \(message)"
            case .projectNotLoaded:
                return "No project loaded"
            }
        }
    }

    /// Summary of zoom configuration across all segments
    public struct ZoomSummary: Codable, Equatable {
        /// Total number of segments
        public let totalSegments: Int
        /// Number of segments with zoom enabled
        public let zoomEnabledSegments: Int
        /// Number of segments with zoom disabled
        public let zoomDisabledSegments: Int
        /// Number of segments with custom configuration
        public let customConfiguredSegments: Int
        /// Segments grouped by intensity
        public let segmentsByIntensity: [Project.Timeline.ZoomConfiguration.ZoomIntensity: Int]
        /// Percentage of timeline with zoom enabled
        public let zoomEnabledPercentage: Double

        public init(
            totalSegments: Int,
            zoomEnabledSegments: Int,
            zoomDisabledSegments: Int,
            customConfiguredSegments: Int,
            segmentsByIntensity: [Project.Timeline.ZoomConfiguration.ZoomIntensity: Int],
            zoomEnabledPercentage: Double
        ) {
            self.totalSegments = totalSegments
            self.zoomEnabledSegments = zoomEnabledSegments
            self.zoomDisabledSegments = zoomDisabledSegments
            self.customConfiguredSegments = customConfiguredSegments
            self.segmentsByIntensity = segmentsByIntensity
            self.zoomEnabledPercentage = zoomEnabledPercentage
        }
    }

    // MARK: - Properties

    /// Currently loaded project
    var project: Project?

    /// Default zoom configuration for segments without explicit configuration
    var defaultConfiguration: ZoomPlanGenerator.Configuration

    // MARK: - Initialization

    /// Initialize the controller
    /// - Parameter defaultConfiguration: Default zoom configuration for segments
    public init(defaultConfiguration: ZoomPlanGenerator.Configuration = .default()) {
        self.defaultConfiguration = defaultConfiguration
    }

    // MARK: - Public Methods

    /// Load a project for zoom section management
    /// - Parameter project: Project to manage
    public func loadProject(_ project: Project) {
        self.project = project
    }

    /// Unload the current project
    public func unloadProject() {
        self.project = nil
    }

    // MARK: - Private Helpers

    func mutateSegment(_ segmentId: String, body: (inout Project.Timeline.Segment) -> Void) throws -> Project {
        guard var project = project else { throw ZoomSectionError.projectNotLoaded }
        guard let index = project.timeline.segments.firstIndex(where: { $0.id == segmentId }) else {
            throw ZoomSectionError.segmentNotFound(segmentId)
        }
        body(&project.timeline.segments[index])
        project.updatedAt = Date()
        self.project = project
        return project
    }

    // MARK: - Segment Zoom Mutations

    /// Set zoom configuration for a specific segment
    /// - Parameters:
    ///   - segmentId: ID of the segment to configure
    ///   - configuration: Zoom configuration to apply
    /// - Returns: Updated project
    /// - Throws: ZoomSectionError if segment not found or configuration is invalid
    public func setZoomConfiguration(
        forSegmentId segmentId: String,
        configuration: Project.Timeline.ZoomConfiguration
    ) throws -> Project {
        return try mutateSegment(segmentId) { $0.zoom = configuration }
    }

    /// Set zoom intensity for a specific segment
    /// - Parameters:
    ///   - segmentId: ID of the segment to configure
    ///   - intensity: Zoom intensity preset
    /// - Returns: Updated project
    /// - Throws: ZoomSectionError if segment not found
    public func setZoomIntensity(
        forSegmentId segmentId: String,
        intensity: Project.Timeline.ZoomConfiguration.ZoomIntensity
    ) throws -> Project {
        let configuration = Project.Timeline.ZoomConfiguration(intensity: intensity)
        return try setZoomConfiguration(forSegmentId: segmentId, configuration: configuration)
    }

    /// Enable zoom for a specific segment
    /// - Parameter segmentId: ID of the segment to enable zoom for
    /// - Returns: Updated project
    /// - Throws: ZoomSectionError if segment not found
    public func enableZoom(forSegmentId segmentId: String) throws -> Project {
        guard let project = project else { throw ZoomSectionError.projectNotLoaded }
        let existingConfig = project.timeline.segments.first(where: { $0.id == segmentId })?.zoom
        // If the segment was previously disabled it carries `intensity = .disabled`.
        // Propagating that here would force the new ZoomConfiguration init back to
        // `enabled = false` (since `.disabled` implies disabled). Coerce to .normal
        // — the user asked to enable zoom, so a meaningful default intensity wins.
        let nextIntensity: Project.Timeline.ZoomConfiguration.ZoomIntensity = {
            if let existing = existingConfig?.intensity, existing != .disabled {
                return existing
            }
            return .normal
        }()
        return try mutateSegment(segmentId) {
            $0.zoom = Project.Timeline.ZoomConfiguration(
                enabled: true,
                minZoomLevel: existingConfig?.minZoomLevel ?? 1.0,
                maxZoomLevel: existingConfig?.maxZoomLevel ?? 2.5,
                intensity: nextIntensity
            )
        }
    }

    /// Disable zoom for a specific segment
    /// - Parameter segmentId: ID of the segment to disable zoom for
    /// - Returns: Updated project
    /// - Throws: ZoomSectionError if segment not found
    public func disableZoom(forSegmentId segmentId: String) throws -> Project {
        return try mutateSegment(segmentId) { $0.zoom = .disabled }
    }

    /// Remove zoom configuration for a specific segment (reverts to defaults)
    /// - Parameter segmentId: ID of the segment to remove configuration from
    /// - Returns: Updated project
    /// - Throws: ZoomSectionError if segment not found
    public func removeZoomConfiguration(forSegmentId segmentId: String) throws -> Project {
        return try mutateSegment(segmentId) { $0.zoom = nil }
    }

    /// Get zoom configuration for a specific segment
    /// - Parameter segmentId: ID of the segment to query
    /// - Returns: Zoom configuration if set, nil otherwise (uses defaults)
    /// - Throws: ZoomSectionError if segment not found
    public func getZoomConfiguration(forSegmentId segmentId: String) throws -> Project.Timeline.ZoomConfiguration? {
        guard let project = project else {
            throw ZoomSectionError.projectNotLoaded
        }

        guard let segment = project.timeline.segments.first(where: { $0.id == segmentId }) else {
            throw ZoomSectionError.segmentNotFound(segmentId)
        }

        return segment.zoom
    }

    /// Get all segments with zoom enabled
    /// - Returns: Array of segment IDs with zoom enabled
    /// - Throws: ZoomSectionError if project not loaded
    public func getSegmentsWithZoomEnabled() throws -> [String] {
        guard let project = project else {
            throw ZoomSectionError.projectNotLoaded
        }

        return project.timeline.segments
            .filter { $0.zoom?.enabled ?? true } // Default to enabled if not set
            .map { $0.id }
    }

    /// Get all segments with zoom disabled
    /// - Returns: Array of segment IDs with zoom disabled
    /// - Throws: ZoomSectionError if project not loaded
    public func getSegmentsWithZoomDisabled() throws -> [String] {
        guard let project = project else {
            throw ZoomSectionError.projectNotLoaded
        }

        return project.timeline.segments
            .filter { segment in
                if let zoom = segment.zoom {
                    return !zoom.enabled
                }
                return false // Default is enabled
            }
            .map { $0.id }
    }

    /// Get zoom configuration for all segments
    /// - Returns: Dictionary mapping segment IDs to their zoom configurations
    /// - Throws: ZoomSectionError if project not loaded
    public func getAllZoomConfigurations() throws -> [String: Project.Timeline.ZoomConfiguration] {
        guard let project = project else {
            throw ZoomSectionError.projectNotLoaded
        }

        var configurations: [String: Project.Timeline.ZoomConfiguration] = [:]

        for segment in project.timeline.segments {
            if let zoom = segment.zoom {
                configurations[segment.id] = zoom
            }
        }

        return configurations
    }

    /// Set the default zoom configuration for segments without explicit configuration
    /// - Parameter configuration: Default configuration to use
    public func setDefaultConfiguration(_ configuration: ZoomPlanGenerator.Configuration) {
        self.defaultConfiguration = configuration
    }

    /// Get the default zoom configuration
    /// - Returns: Current default configuration
    public func getDefaultConfiguration() -> ZoomPlanGenerator.Configuration {
        return defaultConfiguration
    }
}
