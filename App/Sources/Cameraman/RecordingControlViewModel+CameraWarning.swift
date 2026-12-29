//
//  RecordingControlViewModel+CameraWarning.swift
//  Cameraman
//
//  Tells the user when the camera track failed but the screen recording was saved.
//

import AppKit
import EngineKit

extension RecordingControlViewModel {
    func presentCameraFailureAlert() {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "The camera wasn't recorded correctly"
        alert.informativeText = "Your screen recording was saved, but the camera track failed and was left out of the project."
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    /// The camera dropped (unplugged, Continuity Camera lost, session error): say so without
    /// interrupting the screen recording, which keeps going.
    func observeCameraInterruption() {
        removeCameraInterruptionObserver()
        cameraInterruptionNotice = nil
        cameraInterruptionObserver = NotificationCenter.default.addObserver(
            forName: CameraEngine.cameraInterruptedNotification, object: nil, queue: .main
        ) { [weak self] note in
            let reason = note.userInfo?["reason"] as? String ?? "The camera stopped"
            Task { @MainActor [weak self] in
                guard let self, self.isRecording else { return }
                self.cameraInterruptionNotice = "\(reason). The screen is still recording; what the camera recorded is kept if it is usable."
                self.statusText = "Recording... (camera stopped)"
                self.refreshDevices()
            }
        }
    }

    func removeCameraInterruptionObserver() {
        if let observer = cameraInterruptionObserver {
            NotificationCenter.default.removeObserver(observer)
            cameraInterruptionObserver = nil
        }
    }
}
