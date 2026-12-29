//
//  ExportViewModel+Progress.swift
//  App
//

import SwiftUI
import EngineKit

extension ExportViewModel {
    var progressPercentage: Int {
        Int(progress * 100)
    }

    var progressColor: Color {
        switch exportState {
        case .notStarted:
            return .secondary
        case .preparing:
            return .orange
        case .exporting:
            return .blue
        case .completed:
            return .green
        case .failed:
            return .red
        }
    }

    var progressTitle: String {
        switch exportState {
        case .notStarted:
            return "Export"
        case .preparing:
            return "Preparing Export..."
        case .exporting:
            return "Exporting..."
        case .completed:
            return "Export Complete!"
        case .failed:
            return "Export Failed"
        }
    }

    var progressDescription: String {
        switch exportState {
        case .notStarted, .preparing:
            return "Starting..."
        case .exporting:
            return "\(progressPercentage)% complete"
        case .completed:
            return "100% - Complete"
        case .failed:
            return "Export failed"
        }
    }

    var presetSummary: String {
        guard !isGIFPreset else { return "Up to \(gifMaxSize) px · \(gifFrameRate) fps · no sound" }
        let output = selectedPreset.output
        return "\(output.width) × \(output.height) · \(output.fps) fps · \(output.codec == "hevc" ? "HEVC" : "H.264")"
    }

    var estimatedFileSize: String {
        selectedPreset.estimatedSizeText(
            duration: project.timeline.duration,
            qualityMultiplier: qualityMultiplier
        ) ?? "—"
    }

    var estimatedTimeRemaining: String? {
        guard let startTime = exportStartTime,
              exportState == .exporting,
              progress > 0.01 else {
            return nil
        }

        let elapsed = Date().timeIntervalSince(startTime)
        // The first seconds are setup, too noisy to project from.
        guard elapsed > 3, progress > 0.06 else { return nil }
        let estimatedTotal = elapsed / progress
        let remaining = estimatedTotal - elapsed

        if remaining < 60 {
            return "\(Int(remaining))s remaining"
        } else {
            return "\(Int(remaining / 60))m \(Int(remaining.truncatingRemainder(dividingBy: 60)))s remaining"
        }
    }
}
