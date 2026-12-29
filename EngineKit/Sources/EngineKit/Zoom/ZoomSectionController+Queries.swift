//
//  ZoomSectionController+Queries.swift
//  EngineKit
//

import Foundation

extension ZoomSectionController {

    /// Get a summary of zoom configuration across all segments
    /// - Returns: ZoomSummary with statistics
    /// - Throws: ZoomSectionError if project not loaded
    public func getZoomSummary() throws -> ZoomSummary {
        guard let project = project else {
            throw ZoomSectionError.projectNotLoaded
        }

        let totalSegments = project.timeline.segments.count
        var zoomEnabledSegments = 0
        var zoomDisabledSegments = 0
        var customConfiguredSegments = 0
        var segmentsByIntensity: [Project.Timeline.ZoomConfiguration.ZoomIntensity: Int] = [:]
        var totalDurationWithZoom: TimeInterval = 0

        for segment in project.timeline.segments {
            if let zoom = segment.zoom {
                customConfiguredSegments += 1

                if zoom.enabled {
                    zoomEnabledSegments += 1
                    totalDurationWithZoom += (segment.timelineOut - segment.timelineIn)
                } else {
                    zoomDisabledSegments += 1
                }

                if let intensity = zoom.intensity {
                    segmentsByIntensity[intensity, default: 0] += 1
                }
            } else {
                // No explicit configuration, defaults to enabled
                zoomEnabledSegments += 1
                totalDurationWithZoom += (segment.timelineOut - segment.timelineIn)
            }
        }

        let zoomEnabledPercentage = project.timeline.duration > 0
            ? (totalDurationWithZoom / project.timeline.duration) * 100
            : 0

        return ZoomSummary(
            totalSegments: totalSegments,
            zoomEnabledSegments: zoomEnabledSegments,
            zoomDisabledSegments: zoomDisabledSegments,
            customConfiguredSegments: customConfiguredSegments,
            segmentsByIntensity: segmentsByIntensity,
            zoomEnabledPercentage: zoomEnabledPercentage
        )
    }

    /// Set zoom configuration for multiple segments at once
    /// - Parameters:
    ///   - configurations: Dictionary mapping segment IDs to zoom configurations
    /// - Returns: Updated project
    /// - Throws: ZoomSectionError if any segment not found
    public func setZoomConfigurationForMultipleSegments(
        _ configurations: [String: Project.Timeline.ZoomConfiguration]
    ) throws -> Project {
        guard var project = project else {
            throw ZoomSectionError.projectNotLoaded
        }

        var notFoundIds: [String] = []

        for (segmentId, configuration) in configurations {
            if let index = project.timeline.segments.firstIndex(where: { $0.id == segmentId }) {
                project.timeline.segments[index].zoom = configuration
            } else {
                notFoundIds.append(segmentId)
            }
        }

        if !notFoundIds.isEmpty {
            throw ZoomSectionError.segmentNotFound(notFoundIds.joined(separator: ", "))
        }

        project.updatedAt = Date()
        self.project = project
        return project
    }

    /// Enable zoom for all segments
    /// - Returns: Updated project
    /// - Throws: ZoomSectionError if project not loaded
    public func enableZoomForAllSegments() throws -> Project {
        guard var project = project else {
            throw ZoomSectionError.projectNotLoaded
        }

        for index in project.timeline.segments.indices {
            // Only update if zoom is explicitly disabled
            if project.timeline.segments[index].zoom?.enabled == false {
                project.timeline.segments[index].zoom = nil // Revert to default (enabled)
            }
        }

        project.updatedAt = Date()
        self.project = project
        return project
    }

    /// Disable zoom for all segments
    /// - Returns: Updated project
    /// - Throws: ZoomSectionError if project not loaded
    public func disableZoomForAllSegments() throws -> Project {
        guard var project = project else {
            throw ZoomSectionError.projectNotLoaded
        }

        for index in project.timeline.segments.indices {
            project.timeline.segments[index].zoom = .disabled
        }

        project.updatedAt = Date()
        self.project = project
        return project
    }

    /// Get the zoom configuration to use for a specific segment
    /// This returns either the segment's explicit configuration or a default one
    /// - Parameters:
    ///   - segmentId: ID of the segment
    ///   - baseConfiguration: Base configuration to use as defaults
    /// - Returns: ZoomPlanGenerator.Configuration for this segment
    /// - Throws: ZoomSectionError if segment not found
    public func getEffectiveZoomConfiguration(
        forSegmentId segmentId: String,
        baseConfiguration: ZoomPlanGenerator.Configuration
    ) throws -> ZoomPlanGenerator.Configuration {
        guard let project = project else {
            throw ZoomSectionError.projectNotLoaded
        }

        guard let segment = project.timeline.segments.first(where: { $0.id == segmentId }) else {
            throw ZoomSectionError.segmentNotFound(segmentId)
        }

        // If segment has explicit zoom configuration, use it
        if let zoomConfig = segment.zoom {
            if let intensity = zoomConfig.intensity {
                // Use intensity preset
                return intensity.toConfiguration(base: baseConfiguration)
            } else {
                // Use custom configuration
                return ZoomPlanGenerator.Configuration(
                    minZoomLevel: zoomConfig.minZoomLevel,
                    maxZoomLevel: zoomConfig.maxZoomLevel,
                    defaultZoomLevel: baseConfiguration.defaultZoomLevel,
                    zoomInDuration: baseConfiguration.zoomInDuration,
                    zoomOutDuration: baseConfiguration.zoomOutDuration,
                    holdDuration: baseConfiguration.holdDuration,
                    boundingBoxPadding: baseConfiguration.boundingBoxPadding,
                    easingFunction: baseConfiguration.easingFunction,
                    maxZoomsPerMinute: baseConfiguration.maxZoomsPerMinute,
                    minTimeBetweenZooms: baseConfiguration.minTimeBetweenZooms,
                    zoomEnabled: zoomConfig.enabled
                )
            }
        }

        // No explicit configuration, use base
        return baseConfiguration
    }
}
