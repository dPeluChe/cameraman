//
//  ZoomPlanGenerator+Helpers.swift
//  EngineKit
//

import Foundation

extension ZoomPlanGenerator {
    // MARK: - Helpers

    /// Create an empty zoom plan (when zoom is disabled)
    func createEmptyZoomPlan(config: Configuration) -> ZoomPlan {
        let emptyStats = ZoomPlanStats(
            totalZoomEvents: 0,
            totalKeyframes: 0,
            totalZoomedTime: 0,
            zoomedTimePercentage: 0,
            averageZoomLevel: config.defaultZoomLevel,
            maximumZoomLevel: config.defaultZoomLevel,
            averageTimeBetweenZooms: 0,
            zoomsPerMinute: 0,
            timeRange: 0...0
        )

        return ZoomPlan(
            events: [],
            keyframes: [],
            configuration: config,
            stats: emptyStats
        )
    }

    /// Filter windows by importance (remove low-importance windows)
    func filterWindowsByImportance(_ windows: [TelemetryParser.ClickWindow]) -> [TelemetryParser.ClickWindow] {
        guard windows.count > 1 else { return windows }

        // Calculate median importance score
        let sortedScores = windows.map { $0.importanceScore }.sorted()
        let medianIndex = sortedScores.count / 2
        let medianScore = sortedScores[medianIndex]

        // Filter to keep only windows above median importance
        return windows.filter { $0.importanceScore >= medianScore }
    }

    /// Validate zoom rate limits
    func validateZoomRate(
        for windows: [TelemetryParser.ClickWindow],
        duration: TimeInterval,
        config: Configuration
    ) throws {
        guard duration > 0 else { return }

        let zoomsPerMinute = Double(windows.count) / (duration / 60.0)

        if zoomsPerMinute > Double(config.maxZoomsPerMinute) {
            throw ZoomPlanError.zoomRateExceeded(
                Int(zoomsPerMinute),
                config.maxZoomsPerMinute
            )
        }
    }

    /// Keep at most `maxZoomsPerMinute * minutes` windows, preferring the highest-importance
    /// ones. Result is re-sorted by time so downstream `minTimeBetweenZooms` filtering still works.
    func capWindowsToRateLimit(
        _ windows: [TelemetryParser.ClickWindow],
        duration: TimeInterval,
        config: Configuration
    ) -> [TelemetryParser.ClickWindow] {
        guard duration > 0 else { return windows }

        let minutes = duration / 60.0
        let maxAllowed = max(1, Int(ceil(Double(config.maxZoomsPerMinute) * minutes)))
        if windows.count <= maxAllowed { return windows }

        let kept = windows
            .sorted { $0.importanceScore > $1.importanceScore }
            .prefix(maxAllowed)
        return kept.sorted { $0.startTime < $1.startTime }
    }

    /// Calculate zoom level based on bounding box area
    func calculateZoomLevel(for normalizedArea: Double, config: Configuration) -> Double {
        // Smaller area = higher zoom level
        // Larger area = lower zoom level

        // Map area to zoom level (inverse relationship)
        // Area range: ~0.01 (small click cluster) to ~1.0 (full screen)
        // Zoom range: config.minZoomLevel to config.maxZoomLevel

        let clampedArea = max(0.01, min(1.0, normalizedArea))

        // Inverse mapping: smaller area -> higher zoom
        let zoomRange = config.maxZoomLevel - config.minZoomLevel
        let zoomLevel = config.maxZoomLevel - (clampedArea * zoomRange)

        return max(config.minZoomLevel, min(config.maxZoomLevel, zoomLevel))
    }

    /// Generate keyframes from zoom events
    func generateKeyframes(from zoomEvents: [ZoomEvent], config: Configuration) -> [ZoomKeyframe] {
        var allKeyframes: [ZoomKeyframe] = []

        for event in zoomEvents {
            let eventKeyframes = event.generateKeyframes(defaultZoomLevel: config.defaultZoomLevel)
            allKeyframes.append(contentsOf: eventKeyframes)
        }

        // Sort by timestamp
        return allKeyframes.sorted { $0.timestamp < $1.timestamp }
    }

    /// Calculate zoom plan statistics
    func calculateZoomPlanStats(
        events: [ZoomEvent],
        keyframes: [ZoomKeyframe],
        config: Configuration,
        duration: TimeInterval
    ) -> ZoomPlanStats {
        guard !events.isEmpty else {
            return ZoomPlanStats(
                totalZoomEvents: 0,
                totalKeyframes: 0,
                totalZoomedTime: 0,
                zoomedTimePercentage: 0,
                averageZoomLevel: config.defaultZoomLevel,
                maximumZoomLevel: config.defaultZoomLevel,
                averageTimeBetweenZooms: 0,
                zoomsPerMinute: 0,
                timeRange: 0...duration
            )
        }

        // Calculate total zoomed time
        let totalZoomedTime = events.reduce(0) { $0 + $1.totalDuration }
        let zoomedTimePercentage = duration > 0 ? (totalZoomedTime / duration) * 100 : 0

        // Calculate average and max zoom levels
        let zoomLevels = events.map { $0.targetZoomLevel }
        let averageZoomLevel = zoomLevels.reduce(0, +) / Double(zoomLevels.count)
        let maximumZoomLevel = zoomLevels.max() ?? config.defaultZoomLevel

        // Calculate average time between zooms
        let averageTimeBetweenZooms: TimeInterval
        if events.count > 1 {
            let intervals = zip(events, events.dropFirst()).map { $1.zoomInStartTime - $0.zoomOutEndTime }
            averageTimeBetweenZooms = intervals.reduce(0, +) / Double(intervals.count)
        } else {
            averageTimeBetweenZooms = 0
        }

        // Calculate zooms per minute
        let zoomsPerMinute = duration > 0 ? Double(events.count) / (duration / 60.0) : 0

        // Time range
        let timeRange = 0...duration

        return ZoomPlanStats(
            totalZoomEvents: events.count,
            totalKeyframes: keyframes.count,
            totalZoomedTime: totalZoomedTime,
            zoomedTimePercentage: zoomedTimePercentage,
            averageZoomLevel: averageZoomLevel,
            maximumZoomLevel: maximumZoomLevel,
            averageTimeBetweenZooms: averageTimeBetweenZooms,
            zoomsPerMinute: zoomsPerMinute,
            timeRange: timeRange
        )
    }
}
