//
//  RecordingControlViewModel+Stopping.swift
//  App
//

import Foundation
import AppKit
import EngineKit

extension RecordingControlViewModel {
    func endAnnotations() {
        annotations?.finish()
        annotations = nil
        try? HotkeyManager.shared.unregisterHotkey(action: .toggleDrawing)
    }

    /// The system stopped the stream under us: keep what was captured and say why.
    func observeStreamStop() {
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

    func updateElapsedTime() async {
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
