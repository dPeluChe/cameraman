//
//  RecordingControlViewModel+CameraWarning.swift
//  Cameraman
//
//  Tells the user when the camera track failed but the screen recording was saved.
//

import AppKit

extension RecordingControlViewModel {
    func presentCameraFailureAlert() {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "The camera wasn't recorded correctly"
        alert.informativeText = "Your screen recording was saved, but the camera track failed and was left out of the project."
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}
