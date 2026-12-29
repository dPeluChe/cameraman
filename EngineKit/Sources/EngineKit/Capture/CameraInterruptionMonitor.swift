//
//  CameraInterruptionMonitor.swift
//  EngineKit
//
//  Detects a camera that disappears or fails mid-recording (issue #154). Only the notifications
//  macOS guarantees are observed: AVCaptureSession.runtimeErrorNotification and
//  AVCaptureDevice.wasDisconnectedNotification (wasInterruptedNotification is iOS-only).
//

import Foundation
import AVFoundation
import os

/// Why the camera track stopped before the user asked for it.
public struct CameraInterruption: Sendable, Equatable {
    public enum Kind: String, Sendable { case disconnected, runtimeError }
    public let kind: Kind
    /// User-readable description.
    public let reason: String

    public init(kind: Kind, reason: String) {
        self.kind = kind
        self.reason = reason
    }
}

/// Observes one recording's camera. Reports at most one interruption (idempotent): the first
/// event wins and later ones are ignored.
final class CameraInterruptionMonitor: Sendable {
    private struct State: Sendable {
        var fired = false
        var observers: [ObserverToken] = []
    }

    /// NSObjectProtocol is not Sendable; the tokens are only handed back to `removeObserver`.
    private struct ObserverToken: @unchecked Sendable {
        let token: NSObjectProtocol
    }

    private let deviceID: String
    private let center: NotificationCenter
    private let onInterruption: @Sendable (CameraInterruption) -> Void
    private let state = OSAllocatedUnfairLock(initialState: State())

    init(
        deviceID: String,
        center: NotificationCenter = .default,
        onInterruption: @escaping @Sendable (CameraInterruption) -> Void
    ) {
        self.deviceID = deviceID
        self.center = center
        self.onInterruption = onInterruption
    }

    var hasFired: Bool { state.withLock { $0.fired } }

    /// Starts observing. `session` limits runtime errors to this recording's capture session.
    func start(session: AVCaptureSession) {
        let runtime = center.addObserver(
            forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil
        ) { [weak self] note in
            self?.handleRuntimeError(note.userInfo?[AVCaptureSessionErrorKey] as? NSError)
        }
        let disconnect = center.addObserver(
            forName: AVCaptureDevice.wasDisconnectedNotification, object: nil, queue: nil
        ) { [weak self] note in
            self?.handleDisconnect(uniqueID: (note.object as? AVCaptureDevice)?.uniqueID)
        }
        state.withLock { $0.observers = [ObserverToken(token: runtime), ObserverToken(token: disconnect)] }
    }

    /// Always call when the recording ends, interrupted or not.
    func stop() {
        let tokens = state.withLock { s -> [ObserverToken] in
            let t = s.observers
            s.observers = []
            return t
        }
        tokens.forEach { center.removeObserver($0.token) }
    }

    func handleRuntimeError(_ error: NSError?) {
        let detail = error?.localizedDescription ?? "unknown error"
        fire(CameraInterruption(kind: .runtimeError, reason: "The camera failed (\(detail))"))
    }

    /// Ignores other cameras: only the one this recording uses counts.
    func handleDisconnect(uniqueID: String?) {
        guard uniqueID == deviceID else { return }
        fire(CameraInterruption(kind: .disconnected, reason: "The camera was disconnected"))
    }

    private func fire(_ interruption: CameraInterruption) {
        let first = state.withLock { s -> Bool in
            if s.fired { return false }
            s.fired = true
            return true
        }
        if first { onInterruption(interruption) }
    }
}
