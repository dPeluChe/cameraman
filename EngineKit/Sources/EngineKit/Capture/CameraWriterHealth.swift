//
//  CameraWriterHealth.swift
//  EngineKit
//
//  Thread-safe failure state of the camera AVAssetWriter. Written from the capture queue
//  (sample delegate) and read from the CameraEngine actor on stop.
//

import Foundation
import AVFoundation
import os

final class CameraWriterHealth: Sendable {
    private struct State: Sendable {
        var reason: String?
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    var hasFailed: Bool { state.withLock { $0.reason != nil } }

    /// First failure reason recorded (later ones don't overwrite it).
    var failureReason: String? { state.withLock { $0.reason } }

    func markFailed(_ reason: String) {
        state.withLock { if $0.reason == nil { $0.reason = reason } }
    }

    /// Checks the writer state while recording. Returns true when it can keep writing.
    @discardableResult
    func observe(status: AVAssetWriter.Status, error: Error?) -> Bool {
        if status == .writing { return !hasFailed }
        markFailed("Camera writer stopped unexpectedly (\(Self.describe(status))): \(Self.describe(error))")
        return false
    }

    /// `append` returned false.
    func noteAppendFailed(status: AVAssetWriter.Status, error: Error?) {
        markFailed("Camera frame could not be written (\(Self.describe(status))): \(Self.describe(error))")
    }

    /// Evaluates the writer after `finishWriting`. Returns the failure reason, or nil when the file is good.
    @discardableResult
    func evaluateFinish(status: AVAssetWriter.Status, error: Error?, fileURL: URL?) -> String? {
        if status != .completed {
            markFailed("Camera writer did not finish (\(Self.describe(status))): \(Self.describe(error))")
        } else if let fileURL {
            let size = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? NSNumber)?.intValue
            if size == nil || size == 0 {
                markFailed("Camera file is missing or empty")
            }
        }
        return failureReason
    }

    static func describe(_ status: AVAssetWriter.Status) -> String {
        switch status {
        case .unknown: return "unknown"
        case .writing: return "writing"
        case .completed: return "completed"
        case .failed: return "failed"
        case .cancelled: return "cancelled"
        @unknown default: return "status \(status.rawValue)"
        }
    }

    private static func describe(_ error: Error?) -> String {
        error?.localizedDescription ?? "no error"
    }
}
