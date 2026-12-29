//
//  KeystrokeRecorder+Types.swift
//  EngineKit
//
//  Nested types of KeystrokeRecorder (configuration, events, session, errors).
//

import Foundation
import AppKit
import Carbon

extension KeystrokeRecorder {
    /// Configuration for keystroke recording
    public struct Configuration {
        /// Output directory for keystroke files
        public let outputDirectory: URL
        /// Whether to capture modifier keys individually (cmd, option, control, shift)
        public let captureModifiers: Bool
        /// Whether to filter common shortcuts (Cmd+C, Cmd+V, etc.)
        public let filterCommonShortcuts: Bool

        public init(
            outputDirectory: URL,
            captureModifiers: Bool = false,
            filterCommonShortcuts: Bool = true
        ) {
            self.outputDirectory = outputDirectory
            self.captureModifiers = captureModifiers
            self.filterCommonShortcuts = filterCommonShortcuts
        }

        /// Default configuration
        public static func `default`(outputDirectory: URL) -> Configuration {
            return Configuration(
                outputDirectory: outputDirectory,
                captureModifiers: false,
                filterCommonShortcuts: true
            )
        }

        /// Configuration with modifier tracking enabled
        public static func withModifiers(outputDirectory: URL) -> Configuration {
            return Configuration(
                outputDirectory: outputDirectory,
                captureModifiers: true,
                filterCommonShortcuts: true
            )
        }

        /// Configuration with all shortcuts (no filtering)
        public static func raw(outputDirectory: URL) -> Configuration {
            return Configuration(
                outputDirectory: outputDirectory,
                captureModifiers: false,
                filterCommonShortcuts: false
            )
        }
    }

    /// Keystroke event types
    public enum EventType: String, Codable, Equatable {
        case down
        case up
    }

    /// Keystroke event
    public struct Event: Codable {
        /// Timestamp in seconds from recording start
        public let t: Double
        /// Event type (down/up)
        public let type: EventType
        /// Key code (Carbon virtual key code)
        public let keyCode: UInt32
        /// Character representation (if available)
        public let characters: String?
        /// Modifier flags (cmd, option, control, shift)
        public let modifiers: Modifiers
        /// Whether this is a repeated key (key held down)
        public let isRepeat: Bool

        public init(
            t: Double,
            type: EventType,
            keyCode: UInt32,
            characters: String?,
            modifiers: Modifiers,
            isRepeat: Bool
        ) {
            self.t = t
            self.type = type
            self.keyCode = keyCode
            self.characters = characters
            self.modifiers = modifiers
            self.isRepeat = isRepeat
        }

        /// Encode event to JSON for JSONL output
        func encode() throws -> Data {
            let encoder = JSONEncoder()
            return try encoder.encode(self)
        }

        /// Create event from NSEvent
        public static func from(_ event: NSEvent, startTime: Date) -> Event? {
            guard event.type == .keyDown || event.type == .keyUp else {
                return nil
            }

            let type: EventType = event.type == .keyDown ? .down : .up
            let timestamp = Date().timeIntervalSince(startTime)

            // Get character representation
            var characters: String?
            if let chars = event.characters {
                characters = chars
            } else if event.type == .keyDown, let charsIgnoringModifiers = event.charactersIgnoringModifiers {
                characters = charsIgnoringModifiers
            }

            // Extract modifier flags
            let modifiers = Modifiers(
                command: event.modifierFlags.contains(.command),
                option: event.modifierFlags.contains(.option),
                control: event.modifierFlags.contains(.control),
                shift: event.modifierFlags.contains(.shift)
            )

            return Event(
                t: timestamp,
                type: type,
                keyCode: UInt32(event.keyCode),
                characters: characters,
                modifiers: modifiers,
                isRepeat: event.isARepeat
            )
        }

        /// Check if this is a common shortcut that should be filtered
        func isCommonShortcut() -> Bool {
            guard let chars = characters?.lowercased() else {
                return false
            }

            // Common shortcuts to filter (Cmd+C, Cmd+V, etc.)
            let commonShortcuts = ["c", "v", "x", "a", "z", "s", "w", "q", "n", "o", "p"]

            return modifiers.command && commonShortcuts.contains(chars)
        }
    }

    /// Modifier key states
    public struct Modifiers: Codable, Equatable {
        public let command: Bool
        public let option: Bool
        public let control: Bool
        public let shift: Bool

        public init(
            command: Bool = false,
            option: Bool = false,
            control: Bool = false,
            shift: Bool = false
        ) {
            self.command = command
            self.option = option
            self.control = control
            self.shift = shift
        }

        /// String representation of modifiers (e.g., "Cmd+Shift+")
        public func description() -> String {
            var parts: [String] = []
            if command { parts.append("Cmd") }
            if option { parts.append("Option") }
            if control { parts.append("Control") }
            if shift { parts.append("Shift") }
            return parts.joined(separator: "+")
        }

        /// Check if any modifiers are active
        public func isActive() -> Bool {
            return command || option || control || shift
        }
    }

    /// Active recording session
    public class RecordingSession: Codable, Equatable {
        public let sessionId: String
        public let startTime: Date
        public var duration: TimeInterval
        public var eventCount: Int

        public init(sessionId: String) {
            self.sessionId = sessionId
            self.startTime = Date()
            self.duration = 0
            self.eventCount = 0
        }

        // Implement Equatable manually since we have a class
        public static func == (lhs: RecordingSession, rhs: RecordingSession) -> Bool {
            return lhs.sessionId == rhs.sessionId &&
                   lhs.startTime == rhs.startTime &&
                   lhs.duration == rhs.duration &&
                   lhs.eventCount == rhs.eventCount
        }
    }

    /// Recording result
    public struct RecordingResult: Codable, Equatable {
        public let sessionId: String
        public let keysPath: URL
        public let duration: TimeInterval
        public let eventCount: Int

        public init(
            sessionId: String,
            keysPath: URL,
            duration: TimeInterval,
            eventCount: Int
        ) {
            self.sessionId = sessionId
            self.keysPath = keysPath
            self.duration = duration
            self.eventCount = eventCount
        }
    }

    /// Keystroke recorder errors
    public enum KeystrokeError: Error, LocalizedError, Equatable {
        case alreadyRecording
        case notRecording
        case invalidDirectory
        case permissionDenied
        case fileWriteFailed
        case accessibilityPermissionRequired

        public var errorDescription: String? {
            switch self {
            case .alreadyRecording:
                return "A keystroke recording session is already in progress"
            case .notRecording:
                return "No keystroke recording session is currently active"
            case .invalidDirectory:
                return "Invalid output directory"
            case .permissionDenied:
                return "Permission denied to capture keyboard events"
            case .fileWriteFailed:
                return "Failed to write keystroke data to file"
            case .accessibilityPermissionRequired:
                return "Accessibility permission is required to capture keyboard events. Please grant this permission in System Settings > Privacy & Security > Accessibility"
            }
        }
    }
}
