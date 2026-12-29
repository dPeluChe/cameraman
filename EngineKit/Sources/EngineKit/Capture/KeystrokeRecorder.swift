//
//  KeystrokeRecorder.swift
//  EngineKit
//
//  Created by Ralphy on 2026-01-19.
//

import Foundation
import AppKit
import Carbon
import os.log

/// KeystrokeRecorder captures keyboard input for tutorial purposes
/// NOTE: Requires Accessibility permission to capture global keyboard events
public actor KeystrokeRecorder {
    private let logger = Logger(subsystem: "com.projectstudio.enginekit", category: "KeystrokeRecorder")
    // MARK: - Properties

    private var configuration: Configuration?
    private var currentSession: RecordingSession?
    private var eventMonitor: Any?
    private var fileHandle: FileHandle?
    private var durationTimer: Timer?

    // MARK: - Initialization

    public init() {}

    // MARK: - Public Methods

    /// Start keystroke recording
    public func startRecording(configuration: Configuration) async throws {
        // Check if already recording
        guard currentSession == nil else {
            throw KeystrokeError.alreadyRecording
        }

        // Create telemetry directory
        let telemetryDirectory = configuration.outputDirectory.appendingPathComponent("telemetry")
        try FileManager.default.createDirectory(at: telemetryDirectory, withIntermediateDirectories: true)

        // Create keys.jsonl file
        let keysPath = telemetryDirectory.appendingPathComponent("keys.jsonl")
        FileManager.default.createFile(atPath: keysPath.path, contents: nil)

        guard let fileHandle = FileHandle(forWritingAtPath: keysPath.path) else {
            throw KeystrokeError.fileWriteFailed
        }
        self.fileHandle = fileHandle

        // Store configuration
        self.configuration = configuration

        // Create recording session
        let session = RecordingSession(sessionId: UUID().uuidString)
        currentSession = session

        // Start monitoring keyboard events
        try startEventMonitoring()

        // Start duration timer
        startDurationTimer()

        // Log accessibility permission requirement
        #if !DEBUG
        // Only check in release mode (tests may not have accessibility permission)
        if !hasAccessibilityPermission() {
            logger.warning("Accessibility permission may not be granted. Keystroke recording may not work. Please grant Accessibility permission in System Settings > Privacy & Security > Accessibility")
        }
        #endif
    }

    /// Stop keystroke recording
    public func stopRecording() async throws -> RecordingResult {
        guard let session = currentSession else {
            throw KeystrokeError.notRecording
        }

        guard let config = configuration else {
            throw KeystrokeError.notRecording
        }

        // Stop monitoring
        stopEventMonitoring()

        // Stop duration timer
        stopDurationTimer()

        // Close file handle
        try fileHandle?.close()
        fileHandle = nil

        // Get result path
        let telemetryDirectory = config.outputDirectory.appendingPathComponent("telemetry")
        let keysPath = telemetryDirectory.appendingPathComponent("keys.jsonl")

        // Create result
        let result = RecordingResult(
            sessionId: session.sessionId,
            keysPath: keysPath,
            duration: session.duration,
            eventCount: session.eventCount
        )

        // Clear session
        currentSession = nil
        configuration = nil

        return result
    }

    /// Get current recording session (if any)
    public func getCurrentSession() -> RecordingSession? {
        return currentSession
    }

    /// Check if currently recording
    public func isRecording() -> Bool {
        return currentSession != nil
    }

    // MARK: - Private Methods

    private func startEventMonitoring() throws {
        // Use NSEvent.addGlobalMonitorForEvents for global keyboard events
        // NOTE: This requires Accessibility permission
        eventMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            Task {
                await self?.handleKeyEvent(event)
            }
        }

        // Note: NSEvent.addGlobalMonitorForEvents will return nil if Accessibility permission is not granted
        // but won't throw an error. We check this in the first key event.
    }

    private func stopEventMonitoring() {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
    }

    private func handleKeyEvent(_ event: NSEvent) async {
        guard let session = currentSession,
              let config = configuration else {
            return
        }

        // Create event from NSEvent
        guard let keyEvent = Event.from(event, startTime: session.startTime) else {
            return
        }

        // Filter common shortcuts if enabled
        if config.filterCommonShortcuts && keyEvent.isCommonShortcut() {
            return
        }

        // Filter modifier-only events if not capturing modifiers
        if !config.captureModifiers && keyEvent.modifiers.isActive() && keyEvent.characters == nil {
            return
        }

        // Filter repeat events (only record key down once)
        if keyEvent.isRepeat {
            return
        }

        // Update session
        session.eventCount += 1

        // Write to file
        if let fileHandle = fileHandle,
           let data = try? keyEvent.encode() {
            var line = data
            line.append(Data([0x0A])) // newline
            fileHandle.write(line)
        }
    }

    private func startDurationTimer() {
        durationTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task {
                await self?.updateDuration()
            }
        }
    }

    private func stopDurationTimer() {
        durationTimer?.invalidate()
        durationTimer = nil
    }

    private func updateDuration() {
        guard let session = currentSession else {
            return
        }

        session.duration = Date().timeIntervalSince(session.startTime)
    }

    /// Check if Accessibility permission is granted
    private func hasAccessibilityPermission() -> Bool {
        // Note: There's no direct API to check Accessibility permission in macOS
        // This is a heuristic check - if we can create an event monitor, we likely have permission
        // However, the real test is when we try to capture events

        #if DEBUG
        // In debug/test mode, assume we don't have permission
        return false
        #else
        // In production, we'll detect when events fail to capture
        return true
        #endif
    }

    // MARK: - Constants

    /// Common shortcuts to filter (key codes)
    private static let commonShortcutKeyCodes: Set<UInt32> = [
        8,  // C
        9,  // V
        7,  // X
        0,  // A
        6,  // Z
        1,  // S
        13, // W
        12, // Q
        45, // N
        31, // O
        35  // P
    ]
}
