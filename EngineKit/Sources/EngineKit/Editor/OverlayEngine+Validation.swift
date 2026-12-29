//
//  OverlayEngine+Validation.swift
//  EngineKit
//

import Foundation

extension OverlayEngine {
    // MARK: - Helper Methods

    /// Validate time range (start < end, both non-negative)
    func validateTimeRange(start: TimeInterval, end: TimeInterval) throws {
        guard start.isFinite, end.isFinite else {
            throw OverlayError.invalidTimeRange("Times must be finite")
        }
        guard start >= 0 else {
            throw OverlayError.invalidTimeRange("Start time cannot be negative")
        }
        guard end > 0 else {
            throw OverlayError.invalidTimeRange("End time must be positive")
        }
        guard start < end else {
            throw OverlayError.invalidTimeRange("Start time must be less than end time")
        }
    }

    /// Validate overlay fits within project timeline
    func validateOverlayWithinTimeline(
        start: TimeInterval,
        end: TimeInterval,
        timelineDuration: TimeInterval
    ) throws {
        guard start <= timelineDuration else {
            throw OverlayError.overlayOutsideTimeline(
                "Overlay start time (\(start)s) exceeds timeline duration (\(timelineDuration)s)"
            )
        }
        guard end <= timelineDuration else {
            throw OverlayError.overlayOutsideTimeline(
                "Overlay end time (\(end)s) exceeds timeline duration (\(timelineDuration)s)"
            )
        }
    }

    /// Validate animation configuration
    func validateAnimation(
        _ animation: Project.Overlay.Animation,
        overlayDuration: TimeInterval
    ) throws {
        // Validate fade durations don't exceed overlay duration
        let totalAnimationDuration = animation.fadeInDuration + animation.fadeOutDuration

        switch animation.type {
        case .fadeIn:
            guard animation.fadeInDuration <= overlayDuration else {
                throw OverlayError.invalidAnimation(
                    "Fade-in duration (\(animation.fadeInDuration)s) exceeds overlay duration (\(overlayDuration)s)"
                )
            }

        case .fadeOut:
            guard animation.fadeOutDuration <= overlayDuration else {
                throw OverlayError.invalidAnimation(
                    "Fade-out duration (\(animation.fadeOutDuration)s) exceeds overlay duration (\(overlayDuration)s)"
                )
            }

        case .fadeInOut:
            guard totalAnimationDuration <= overlayDuration else {
                throw OverlayError.invalidAnimation(
                    "Total animation duration (\(totalAnimationDuration)s) exceeds overlay duration (\(overlayDuration)s)"
                )
            }

        case .drawOn:
            if let drawOnDuration = animation.drawOnDuration {
                guard drawOnDuration <= overlayDuration else {
                    throw OverlayError.invalidAnimation(
                        "Draw-on duration (\(drawOnDuration)s) exceeds overlay duration (\(overlayDuration)s)"
                    )
                }
            }

        case .none:
            break
        }
    }

    func validateConfiguration(
        _ overlay: Project.Overlay,
        timelineDuration: TimeInterval
    ) throws {
        if let error = EditorValidation.validateOverlay(overlay, timelineDuration: timelineDuration) {
            throw OverlayError.invalidConfiguration(error.localizedDescription)
        }
    }
}
