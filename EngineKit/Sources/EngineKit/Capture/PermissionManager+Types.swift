//
//  PermissionManager+Types.swift
//  EngineKit
//
//  Nested types of PermissionManager (errors, statuses, health check result, settings panes).
//

import Foundation

extension PermissionManager {
    /// Errors that can occur during permission checks
    public enum PermissionError: Error, LocalizedError {
        case screenRecordingDenied
        case microphoneDenied
        case cameraDenied
        case accessibilityDenied
        case microphoneUnavailable
        case cameraUnavailable

        public var errorDescription: String? {
            switch self {
            case .screenRecordingDenied:
                return "Screen recording permission is denied. Please grant permission in System Settings > Privacy & Security > Screen Recording"
            case .microphoneDenied:
                return "Microphone permission is denied. Please grant permission in System Settings > Privacy & Security > Microphone"
            case .cameraDenied:
                return "Camera permission is denied. Please grant permission in System Settings > Privacy & Security > Camera"
            case .accessibilityDenied:
                return "Accessibility permission is required to capture the cursor for synthetic cursor / zoom suggestions. Please grant permission in System Settings > Privacy & Security > Accessibility"
            case .microphoneUnavailable:
                return "Microphone is not available on this device"
            case .cameraUnavailable:
                return "Camera is not available on this device"
            }
        }
    }

    /// Permission status for a specific permission type
    public enum PermissionStatus {
        case authorized
        case denied
        case notDetermined
    }

    /// Health check result containing permission statuses
    public struct HealthCheckResult {
        public let screenRecording: PermissionStatus
        public let microphone: PermissionStatus
        public let camera: PermissionStatus
        public let accessibility: PermissionStatus
        public let isHealthy: Bool

        /// Check if all required permissions for a specific recording configuration are granted
        /// - Parameters:
        ///   - needsScreenRecording: Whether screen recording permission is required
        ///   - needsMicrophone: Whether microphone permission is required
        ///   - needsCamera: Whether camera permission is required
        ///   - needsAccessibility: Whether accessibility permission is required for cursor telemetry
        /// - Returns: true if all required permissions are granted
        public func canRecord(
            needsScreenRecording: Bool = true,
            needsMicrophone: Bool = false,
            needsCamera: Bool = false,
            needsAccessibility: Bool = false
        ) -> Bool {
            if needsScreenRecording && screenRecording != .authorized {
                return false
            }
            if needsMicrophone && microphone != .authorized {
                return false
            }
            if needsCamera && camera != .authorized {
                return false
            }
            if needsAccessibility && accessibility != .authorized {
                return false
            }
            return true
        }

        /// Get a description of any missing permissions
        /// - Parameters:
        ///   - needsScreenRecording: Whether screen recording permission is required
        ///   - needsMicrophone: Whether microphone permission is required
        ///   - needsCamera: Whether camera permission is required
        ///   - needsAccessibility: Whether accessibility permission is required for cursor telemetry
        /// - Returns: Array of missing permission descriptions
        public func missingPermissions(
            needsScreenRecording: Bool = true,
            needsMicrophone: Bool = false,
            needsCamera: Bool = false,
            needsAccessibility: Bool = false
        ) -> [String] {
            var missing: [String] = []
            if needsScreenRecording && screenRecording != .authorized {
                missing.append("Screen Recording")
            }
            if needsMicrophone && microphone != .authorized {
                missing.append("Microphone")
            }
            if needsCamera && camera != .authorized {
                missing.append("Camera")
            }
            if needsAccessibility && accessibility != .authorized {
                missing.append("Accessibility")
            }
            return missing
        }
    }

    /// Privacy permissions that map to a System Settings pane.
    public enum Kind {
        case screenRecording, camera, microphone, accessibility

        var settingsAnchor: String {
            switch self {
            case .screenRecording: return "Privacy_ScreenCapture"
            case .camera: return "Privacy_Camera"
            case .microphone: return "Privacy_Microphone"
            case .accessibility: return "Privacy_Accessibility"
            }
        }
    }
}
