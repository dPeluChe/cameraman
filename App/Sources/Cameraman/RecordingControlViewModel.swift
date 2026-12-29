//
//  RecordingControlViewModel.swift
//  App
//
//  Created by Ralphy on 2026-01-19.
//

import Foundation
import Combine
import AppKit
import CoreVideo
import AVFoundation
import EngineKit

/// View model for recording controls
@MainActor
class RecordingControlViewModel: ObservableObject {
    // Set to true to enable verbose recording logs
    private let debugLoggingEnabled = false

    @Published var isRecording = false
    @Published var isPaused = false
    @Published var elapsedTime = "00:00"
    @Published var statusText = "Ready to record"
    /// Set when the camera drops mid-recording; the screen keeps recording. Cleared on the next start.
    @Published var cameraInterruptionNotice: String?
    @Published var includeCamera = true
    @Published var includeMicrophone = true
    @Published var includeSystemAudio = true
    /// Detected inputs. Selection is a device UID (nil = system default), remembered between launches
    /// and ignored when that device is no longer plugged in.
    @Published var cameras: [CameraEngine.CameraDevice] = []
    @Published var microphones: [AudioInputDevice] = []
    @Published var selectedCameraID: String? = UserDefaults.standard.string(forKey: "recording.cameraDeviceID") {
        didSet { UserDefaults.standard.set(selectedCameraID, forKey: "recording.cameraDeviceID") }
    }
    @Published var selectedMicrophoneID: String? = UserDefaults.standard.string(forKey: "recording.micDeviceID") {
        didSet { UserDefaults.standard.set(selectedMicrophoneID, forKey: "recording.micDeviceID") }
    }
    @Published var hideSystemCursor = false
    /// Draw-on-screen tools during the recording. Only for display capture: window and app capture
    /// never include other windows, so the drawing would not reach the video.
    @Published var liveAnnotations: Bool = UserDefaults.standard.bool(forKey: "recording.liveAnnotations") {
        didSet { UserDefaults.standard.set(liveAnnotations, forKey: "recording.liveAnnotations") }
    }
    var supportsLiveAnnotations: Bool { selectedConfig?.sourceType == .display }
    @Published var lastRecordingURL: URL?
    @Published var recordingQuality: RecordingQuality = .native
    /// Self-timer before recording starts; 0 = off. Remembered between launches.
    @Published var countdownSeconds: Int = UserDefaults.standard.object(forKey: "recording.countdownSeconds") as? Int ?? 3 {
        didSet { UserDefaults.standard.set(countdownSeconds, forKey: "recording.countdownSeconds") }
    }
    /// From the click on Start until capture runs or is cancelled, countdown included.
    @Published private(set) var isStarting = false
    /// Set while the microphone sends nothing, so nobody records minutes of silence without knowing.
    @Published private(set) var micWarning: String?
    private var micName = ""
    /// Selected capture area in display points (top-left origin). nil = full display.
    @Published var selectedArea: CGRect?

    private var selectedConfig: CaptureEngine.CaptureConfiguration?
    /// The currently selected display source (derived from selectedConfig).
    var selectedDisplaySource: SourceSelector.DisplaySource? { selectedConfig?.display }

    private var timer: Timer?
    private var recordingSession: Recorder.RecordingSession?
    private var recordingIndicator: RecordingIndicatorWindow?
    private var annotations: LiveAnnotationController?
    private var streamStopObserver: NSObjectProtocol?
    var cameraInterruptionObserver: NSObjectProtocol?
    /// The Stop button and the stream-stopped notice can race; only one may finalize.
    private var isStopping = false

    private var deviceObservers: [NSObjectProtocol] = []

    init() {
        refreshDevices()
        let names: [Notification.Name] = [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification]
        deviceObservers = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.refreshDevices() }
            }
        }
    }

    deinit {
        if let observer = streamStopObserver { NotificationCenter.default.removeObserver(observer) }
        if let observer = cameraInterruptionObserver { NotificationCenter.default.removeObserver(observer) }
        deviceObservers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    func refreshDevices() {
        microphones = AudioInputDevices.list()
        Task { cameras = await CameraEngine.shared.listAvailableCameras() }
    }

    /// The saved device if it is still connected, otherwise nil so the system default is used.
    private var activeCameraID: String? { cameras.contains { $0.id == selectedCameraID } ? selectedCameraID : nil }
    private var activeMicrophoneID: String? { microphones.contains { $0.id == selectedMicrophoneID } ? selectedMicrophoneID : nil }

    private func log(_ message: String) {
        if debugLoggingEnabled {
            LogDebug(.capture, "[REC] \(message)")
        }
    }

    func configureSource(_ source: RecordingSourceSelectorView.CaptureSource) async {
        // Reset area selection when source changes
        selectedArea = nil

        // Convert UI selection to CaptureConfiguration
        switch source {
        case .display(let displaySource):
            selectedConfig = CaptureEngine.CaptureConfiguration(
                sourceType: .display,
                display: displaySource,
                captureSystemAudio: includeSystemAudio,
                frameRate: 60,
                pixelFormat: kCVPixelFormatType_32BGRA
            )
            statusText = "Selected: \(displaySource.name)"

        case .window(let windowSource):
            selectedConfig = CaptureEngine.CaptureConfiguration(
                sourceType: .window,
                window: windowSource,
                captureSystemAudio: includeSystemAudio,
                frameRate: 60,
                pixelFormat: kCVPixelFormatType_32BGRA
            )
            statusText = "Selected: \(windowSource.title)"

        case .application(let appSource):
            selectedConfig = CaptureEngine.CaptureConfiguration(
                sourceType: .application,
                application: appSource,
                captureSystemAudio: includeSystemAudio,
                frameRate: 60,
                pixelFormat: kCVPixelFormatType_32BGRA
            )
            statusText = "Selected: \(appSource.name)"
        }
    }

    func startRecording() async {
        log("startRecording() called")
        guard !isRecording, !isStarting else {
            log("Already recording, ignoring start request")
            return
        }

        guard let config = selectedConfig else {
            log("No configuration selected")
            statusText = "Please select a source first"
            return
        }

        isStarting = true
        defer {
            isStarting = false
            if !isRecording { RecordingFolders.removeEmpty() }
        }

        log("Configuration selected: \(config)")
        statusText = "Requesting permissions..."
        do {
            var includeCameraForSession = includeCamera
            var includeMicrophoneForSession = includeMicrophone

            // Check permissions first
            log("Requesting screen permission...")
            let permissionManager = PermissionManager.shared
            let screenPermission = await permissionManager.requestScreenRecordingPermission()
            log("Screen permission result: \(screenPermission)")
            guard screenPermission == .authorized else {
                log("Screen permission denied")
                statusText = "Screen recording permission denied"
                return
            }

            if includeCameraForSession {
                log("Requesting camera permission...")
                let cameraPermission = await permissionManager.requestCameraPermission()
                log("Camera permission result: \(cameraPermission)")

                if cameraPermission != .authorized {
                    log("Camera permission denied. Disabling camera but continuing recording.")
                    // Don't abort, just disable camera for this session
                    includeCameraForSession = false
                    // Update status to warn user
                    statusText = "Camera denied - Recording Screen Only"
                    // Continue...
                }
            }

            if includeMicrophoneForSession {
                log("Requesting microphone permission...")
                let micPermission = await permissionManager.requestMicrophonePermission()
                log("Microphone permission result: \(micPermission)")

                if micPermission != .authorized {
                    log("Microphone permission denied. Disabling mic but continuing recording.")
                    includeMicrophoneForSession = false
                    statusText = "Mic denied - Recording Screen Only"
                }
            }

            // Cursor telemetry requires Accessibility permission for global event monitoring.
            // Don't block recording if denied, but warn so the user knows the synthetic cursor
            // and zoom suggestions won't have cursor data.
            log("Checking accessibility permission for cursor telemetry...")
            let accessibilityPermission = await permissionManager.requestAccessibilityPermission()
            log("Accessibility permission result: \(accessibilityPermission)")
            if accessibilityPermission != .authorized {
                log("Accessibility permission denied. Cursor telemetry will be limited.")
                statusText = "Accessibility denied - cursor/zoom telemetry disabled"
            }

            statusText = "Starting recording..."
            log("Permissions OK. Preparing output URL...")

            // Create output URL (directory for all recording files)
            let recordingsPath = AppDirectories.recordings
            try FileManager.default.createDirectory(at: recordingsPath, withIntermediateDirectories: true)
            let timestamp = ISO8601DateFormatter().string(from: Date())
            // NOTE: outputURL is a DIRECTORY, not a file. Recorder will create screen.mov, camera.mov, etc. inside it
            let outputURL = recordingsPath.appendingPathComponent("recording_\(timestamp)")
            try FileManager.default.createDirectory(at: outputURL, withIntermediateDirectories: true)
            log("Output directory: \(outputURL.path)")

            // The display being recorded, not wherever the app window happens to be: countdown and REC go there.
            let recordedScreen = selectedDisplaySource.flatMap { NSScreen.screen(withDisplayID: $0.id) }

            // After permissions and setup, so system prompts never land during the countdown.
            if countdownSeconds > 0 {
                statusText = "Starting in \(countdownSeconds)…"
                let go = await CountdownWindow().run(seconds: countdownSeconds, on: recordedScreen) { [weak self] remaining in
                    self?.statusText = "Starting in \(remaining)…"
                }
                guard go else { statusText = "Cancelled"; return }
                // Let the countdown window leave the screen before capture begins.
                try? await Task.sleep(for: .milliseconds(250))
            }

            // Show the REC indicator before capture starts so it can be excluded from the recording.
            let indicator = RecordingIndicatorWindow()
            indicator.show(on: recordedScreen)
            recordingIndicator = indicator

            var excludedWindowIDs = indicator.windowNumbers
            if liveAnnotations, supportsLiveAnnotations, let recordedScreen {
                let controller = LiveAnnotationController()
                controller.show(on: recordedScreen)
                excludedWindowIDs += controller.excludedWindowIDs
                annotations = controller
                if HotkeyManager.shared.getEnabled() {
                    try? HotkeyManager.shared.registerHotkey(.defaultToggleDrawing)
                }
            }

            // Recreate config with current system audio + quality + area settings
            let screenConfig = CaptureEngine.CaptureConfiguration(
                sourceType: config.sourceType,
                display: config.display,
                window: config.window,
                application: config.application,
                captureSystemAudio: includeSystemAudio,
                frameRate: config.frameRate,
                pixelFormat: config.pixelFormat,
                quality: recordingQuality,
                captureRect: selectedArea,
                hideSystemCursor: hideSystemCursor,
                excludedWindowIDs: excludedWindowIDs
            )

            // Create camera configuration if needed
            var cameraConfig: CameraEngine.CameraConfiguration?
            if includeCameraForSession {
                cameraConfig = CameraEngine.CameraConfiguration(
                    deviceID: activeCameraID,
                    resolutionPreset: .hd1080,
                    frameRate: 30,
                    codec: .h264,
                    syncOffsetMs: 0
                )
            }

            micName = microphones.first { $0.id == activeMicrophoneID }?.name
                ?? AVCaptureDevice.default(for: .audio)?.localizedName ?? "the microphone"

            // Create recording configuration
            let config = Recorder.RecordingConfiguration(
                screenConfig: screenConfig,
                cameraConfig: cameraConfig,
                captureMicAudio: includeMicrophoneForSession,
                micDeviceID: activeMicrophoneID
            )

            // Start recording
            log("Calling Recorder.shared.startRecording...")
            let recorder = Recorder.shared
            recordingSession = try await recorder.startRecording(
                config: config,
                outputURL: outputURL
            )
            log("Recorder started successfully. Session: \(String(describing: recordingSession))")
            annotations?.startClock(at: recordingSession?.startTime ?? Date())

            // Start timer
            timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    await self?.updateElapsedTime()
                }
            }

            statusText = "Recording..."
            isRecording = true
            observeStreamStop()
            observeCameraInterruption()

            if debugLoggingEnabled { LogDebug(.capture, "Recording indicator shown") }

        } catch {
            statusText = "Error: \(error.localizedDescription)"
            log("Failed to start recording: \(error)")
            if debugLoggingEnabled { dump(error) }

            // Clean up state
            recordingIndicator?.hide()
            recordingIndicator = nil
            endAnnotations()
            isRecording = false
            recordingSession = nil
            timer?.invalidate()
            timer = nil
        }
    }

    private func endAnnotations() {
        annotations?.finish()
        annotations = nil
        try? HotkeyManager.shared.unregisterHotkey(action: .toggleDrawing)
    }

    /// The system stopped the stream under us: keep what was captured and say why.
    private func observeStreamStop() {
        streamStopObserver = NotificationCenter.default.addObserver(
            forName: CaptureEngine.streamStoppedNotification, object: nil, queue: .main
        ) { [weak self] note in
            let reason = note.userInfo?["reason"] as? String ?? "unknown reason"
            Task { @MainActor [weak self] in
                guard let self, self.isRecording else { return }
                await self.stopRecording()
                if !self.statusText.hasPrefix("Error") {
                    self.statusText = "Recording stopped (\(reason)). What was captured has been saved."
                }
            }
        }
    }

    func toggleDrawing() { annotations?.toggleDrawing() }

    func stopRecording() async {
        guard isRecording, !isStopping, let session = recordingSession else { return }
        isStopping = true
        defer { isStopping = false }
        if let observer = streamStopObserver {
            NotificationCenter.default.removeObserver(observer)
            streamStopObserver = nil
        }

        removeCameraInterruptionObserver()

        statusText = "Stopping recording..."

        // Stop timer
        timer?.invalidate()
        timer = nil

        do {
            let recorder = Recorder.shared
            let result = try await recorder.stopRecording(session: session)

            lastRecordingURL = result.screenVideoPath
            statusText = "Saved: \(result.screenVideoPath.lastPathComponent)"
            LogInfo(.capture, "Recording saved to: \(result.screenVideoPath) (\(result.duration)s)")

            let library = ProjectLibrary.shared
            
            let recordingState = RecordingStateManager.shared
            if let targetId = recordingState.targetProjectId {
                _ = try await library.addTake(projectId: targetId, recordingResult: result)
                statusText = "Take added to project"
                LogInfo(.capture, "Take added to project: \(targetId)")
                
                // Notify editor to refresh
                NotificationCenter.default.post(name: .projectUpdated, object: targetId)
                
                // Reset target after successful add
                recordingState.targetProjectId = nil
            } else {
                let projectId = try await library.createProject(from: result)

                // Open the editor for the newly created project
                NotificationCenter.default.post(name: .openProject, object: projectId)
            }

            if let cameraPath = result.cameraVideoPath {
                LogDebug(.capture, "Camera: \(cameraPath.lastPathComponent)")
            }
            if let cameraWarning = result.cameraWarning {
                statusText = "Screen saved, but the camera wasn't recorded correctly"
                LogWarning(.capture, "Camera track dropped: \(cameraWarning)")
                presentCameraFailureAlert()
            } else if let notice = cameraInterruptionNotice {
                statusText = "Screen saved. \(notice)"
            }
            if let micPath = result.micAudioPath {
                LogDebug(.capture, "Mic audio: \(micPath.lastPathComponent)")
            }
        } catch {
            statusText = "Error: \(error.localizedDescription)"
            LogError(.capture, "Failed to stop recording: \(error)")
        }

        isRecording = false
        isPaused = false
        elapsedTime = "00:00"
        micWarning = nil
        recordingSession = nil
        RecordingFolders.removeEmpty()

        endAnnotations()

        // Hide recording indicator
        recordingIndicator?.hide()
        recordingIndicator = nil
        LogDebug(.capture, "Recording indicator hidden")
    }

    func pauseResumeRecording() async {
        guard isRecording, let session = recordingSession else { return }

        do {
            let recorder = Recorder.shared
            
            if isPaused {
                statusText = "Resuming..."
                try await recorder.resumeRecording(session: session)
                isPaused = false
                annotations?.resumeClock()
                statusText = "Recording..."
                LogInfo(.capture, "Recording resumed")
            } else {
                statusText = "Pausing..."
                try await recorder.pauseRecording(session: session)
                isPaused = true
                annotations?.pauseClock()
                statusText = "Paused"
                LogInfo(.capture, "Recording paused")
            }
        } catch {
            statusText = "Error: \(error.localizedDescription)"
            LogError(.capture, "Failed to pause/resume recording: \(error)")
        }
    }

    // MARK: - Permission gate (Step 0)

    @Published var screenStatus: PermissionManager.PermissionStatus = .notDetermined
    @Published var cameraStatus: PermissionManager.PermissionStatus = .notDetermined
    @Published var micStatus: PermissionManager.PermissionStatus = .notDetermined
    @Published var accessibilityStatus: PermissionManager.PermissionStatus = .notDetermined

    /// Core media permissions must be authorized before the user can pick a source / record.
    var allRequiredPermissionsGranted: Bool {
        screenStatus == .authorized && cameraStatus == .authorized && micStatus == .authorized
    }

    func refreshPermissions() async {
        let health = await PermissionManager.shared.performHealthCheck()
        screenStatus = health.screenRecording
        cameraStatus = health.camera
        micStatus = health.microphone
        accessibilityStatus = health.accessibility
    }

    /// Request all three in sequence. For first-run (undetermined) permissions this shows the
    /// native prompts back-to-back (Camera → Mic → Screen) — Camera/Mic grant instantly with no
    /// relaunch; only Screen Recording needs a reopen. Denied ones can't be re-prompted, so the
    /// per-row "Open Settings" handles those.
    func requestAllPermissions() async {
        if cameraStatus == .notDetermined { _ = await PermissionManager.shared.requestCameraPermission() }
        if micStatus == .notDetermined { _ = await PermissionManager.shared.requestMicrophonePermission() }
        if screenStatus != .authorized { _ = await PermissionManager.shared.requestScreenRecordingPermission() }
        await refreshPermissions()
    }

    func requestScreenPermission() async {
        _ = await PermissionManager.shared.requestScreenRecordingPermission()
        await refreshPermissions()
    }

    func requestCameraPermission() async {
        // requestAccess only prompts when undetermined; once denied it no-ops, so send
        // the user to the right Settings pane instead.
        if cameraStatus == .denied {
            await PermissionManager.shared.openSystemSettings(for: .camera)
        } else {
            _ = await PermissionManager.shared.requestCameraPermission()
        }
        await refreshPermissions()
    }

    func requestMicPermission() async {
        if micStatus == .denied {
            await PermissionManager.shared.openSystemSettings(for: .microphone)
        } else {
            _ = await PermissionManager.shared.requestMicrophonePermission()
        }
        await refreshPermissions()
    }

    func requestAccessibilityPermission() async {
        if accessibilityStatus == .denied {
            await PermissionManager.shared.openSystemSettings(for: .accessibility)
        } else {
            _ = await PermissionManager.shared.requestAccessibilityPermission()
        }
        await refreshPermissions()
    }

    private func updateElapsedTime() async {
        guard let session = recordingSession else { return }

        // Calculate elapsed time from session
        if let start = session.startTime {
            let elapsed = Date().timeIntervalSince(start)
            let minutes = Int(elapsed) / 60
            let seconds = Int(elapsed) % 60
            elapsedTime = String(format: "%02d:%02d", minutes, seconds)
        }

        let warning = session.isMicSilent ? "No sound from \(micName)" : nil
        if warning != micWarning {
            micWarning = warning
            recordingIndicator?.setWarning(warning)
            if let warning { LogWarning(.capture, warning) }
        }
    }

    func showLastRecordingInFinder() {
        guard let url = lastRecordingURL else {
            LogWarning(.capture, "No recording to show")
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func openRecordingsFolder() {
        try? FileManager.default.createDirectory(at: AppDirectories.recordings, withIntermediateDirectories: true)
        NSWorkspace.shared.open(AppDirectories.recordings)
    }
}
