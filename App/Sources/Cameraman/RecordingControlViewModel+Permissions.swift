//
//  RecordingControlViewModel+Permissions.swift
//  App
//

import Foundation
import EngineKit

extension RecordingControlViewModel {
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
}
