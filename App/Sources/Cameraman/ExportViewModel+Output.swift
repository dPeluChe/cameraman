//
//  ExportViewModel+Output.swift
//  App
//

import Foundation
import EngineKit

extension ExportViewModel {
    var fileExtension: String {
        selectedPreset.id.contains("gif") ? "gif" : "mp4"
    }

    var sanitizedOutputBaseName: String {
        let trimmed = outputFilename.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        let lastPathComponent = (trimmed as NSString).lastPathComponent
        let lowercased = lastPathComponent.lowercased()
        if lowercased.hasSuffix(".mp4") || lowercased.hasSuffix(".gif") {
            return (lastPathComponent as NSString).deletingPathExtension
        }

        return lastPathComponent
    }

    func refreshOutputURL() {
        guard !sanitizedOutputBaseName.isEmpty else {
            outputURL = outputDirectory
            return
        }

        outputURL = outputDirectory.appendingPathComponent(resolvedOutputFilename)
    }

    func finalizeExport(tempURL: URL) {
        let destinationURL = outputURL
        LogInfo(.export, "Saving final export from temporary file: \(tempURL.path)")
        LogInfo(.export, "Final export destination: \(destinationURL.path)")

        let didStartAccess = outputDirectory.startAccessingSecurityScopedResource()
        LogInfo(.export, "Security scoped access for export folder: \(didStartAccess ? "granted" : "not required")")

        defer {
            if didStartAccess {
                outputDirectory.stopAccessingSecurityScopedResource()
            }
        }

        do {
            let fileManager = FileManager.default
            try fileManager.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

            if tempURL.standardizedFileURL != destinationURL.standardizedFileURL {
                if fileManager.fileExists(atPath: destinationURL.path) {
                    try fileManager.removeItem(at: destinationURL)
                }
                try fileManager.copyItem(at: tempURL, to: destinationURL)
            }

            exportState = .completed
            progress = 1.0
            progressMessage = "Export complete."
            exportResult = destinationURL
            showSuccessAlert = true
            LogInfo(.export, "Export saved to final destination: \(destinationURL.path)")
        } catch {
            exportState = .failed
            progressMessage = "Export failed while saving file."
            errorMessage = "Failed to save export: \(error.localizedDescription)"
            LogError(.export, "Failed to save final export to \(destinationURL.path): \(error.localizedDescription)")
        }
    }
}
