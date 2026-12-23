//
//  ExportView.swift
//  App
//
//  Created by Ralphy on 2026-01-20.
//

import Combine
import SwiftUI
import EngineKit
import UniformTypeIdentifiers
import AppKit

// MARK: - Export View (Modal)

struct ExportView: View {
    let project: Project
    let projectDirectory: URL
    let onExportComplete: (URL?) -> Void
    let onCancel: () -> Void

    @StateObject private var viewModel: ExportViewModel
    @Environment(\.dismiss) private var dismiss

    init(
        project: Project,
        projectDirectory: URL,
        mutedTracks: Set<TimelineTrackKind> = [],
        zoomPlan: ZoomPlanGenerator.ZoomPlan? = nil,
        cursorPlan: CursorPlan? = nil,
        onExportComplete: @escaping (URL?) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.project = project
        self.projectDirectory = projectDirectory
        self.onExportComplete = onExportComplete
        self.onCancel = onCancel
        _viewModel = StateObject(wrappedValue: ExportViewModel(
            project: project,
            projectDirectory: projectDirectory,
            mutedTracks: mutedTracks,
            zoomPlan: zoomPlan,
            cursorPlan: cursorPlan
        ))
    }

    var body: some View {
        VStack(spacing: 0) {
            header

            Divider()

            if viewModel.exportState == .notStarted {
                configurationContent
                Divider()
                footer
            } else {
                progressContent
            }
        }
        .frame(width: 520, height: 600)
        .onAppear {
            viewModel.setupExportEngine()
        }
    }

    private var header: some View {
        SheetHeader("Export Video") {
            if viewModel.exportState == .notStarted {
                Button("Cancel") {
                    dismiss()
                    onCancel()
                }
                .buttonStyle(.bordered)
            } else if viewModel.exportState == .completed || viewModel.exportState == .failed {
                Button("Done") {
                    dismiss()
                    if viewModel.exportState == .completed {
                        onExportComplete(viewModel.exportResult)
                    } else {
                        onCancel()
                    }
                }
                .buttonStyle(.bordered)
            } else {
                Button("Cancel Export") {
                    Task {
                        await viewModel.cancelExport()
                        dismiss()
                        onCancel()
                    }
                }
                .buttonStyle(.bordered)
            }
        }
    }

    // MARK: - Configuration Content

    private var configurationContent: some View {
        Form {
            Section("Format") {
                LabeledContent {
                    Picker("Preset", selection: $viewModel.selectedPreset) {
                        ForEach(ExportViewModel.availablePresets, id: \.id) { preset in
                            Text(preset.name).tag(preset)
                        }
                    }
                    .labelsHidden()
                } label: {
                    Text("Preset")
                    Text(viewModel.presetSummary)
                }

                if viewModel.isGIFPreset {
                    gifOptions
                } else {
                    Picker("Quality", selection: $viewModel.qualityMultiplier) {
                        Text("Smaller").tag(0.6)
                        Text("Standard").tag(1.0)
                        Text("Higher").tag(1.5)
                    }
                    .pickerStyle(.segmented)
                    .help("Changes the size and the picture quality; the estimate below follows it")

                    Picker("Loudness", selection: $viewModel.loudnessTarget) {
                        Text("As mixed").tag(LoudnessTarget?.none)
                        ForEach(LoudnessTarget.allCases, id: \.self) { target in
                            Text(target.label).tag(LoudnessTarget?.some(target))
                        }
                    }
                    .help("Sets the whole video's sound to this level, with peaks held under −1 dBTP")
                }
            }

            Section("Include") {
                if viewModel.offersSubtitles {
                    Toggle("Subtitles", isOn: $viewModel.includeSubtitles)
                        .help("Burn the timeline's subtitles into the video")
                }
                Toggle(isOn: $viewModel.includeCameramanWatermark) {
                    Text("Cameraman badge")
                    Text("Helps others find the app. A small badge in a corner, away from your camera.")
                }
            }

            Section("Save to") {
                LabeledContent("Name") {
                    HStack(spacing: Spacing.xs) {
                        TextField("Name", text: $viewModel.outputFilename)
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                        Text(".\(viewModel.fileExtensionForDisplay)")
                            .foregroundStyle(.secondary)
                    }
                }
                LabeledContent("Folder") {
                    HStack {
                        Text(viewModel.outputDirectoryDisplayName)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Button("Choose…") { viewModel.showFilePicker = true }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .fileImporter(
            isPresented: $viewModel.showFilePicker,
            allowedContentTypes: [.folder],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first {
                    viewModel.setOutputDirectory(url)
                }
            case .failure(let error):
                viewModel.errorMessage = error.localizedDescription
            }
        }
        .alert("Export Error", isPresented: .constant(viewModel.errorMessage != nil)) {
            Button("OK") {
                viewModel.errorMessage = nil
            }
        } message: {
            if let errorMessage = viewModel.errorMessage {
                Text(errorMessage)
            }
        }
    }

    @ViewBuilder
    private var gifOptions: some View {
        Picker("Frame rate", selection: $viewModel.gifFrameRate) {
            Text("10 fps").tag(10)
            Text("15 fps").tag(15)
            Text("24 fps").tag(24)
        }
        .pickerStyle(.segmented)
        Picker("Longest side", selection: $viewModel.gifMaxSize) {
            Text("480 px").tag(480)
            Text("800 px").tag(800)
            Text("1200 px").tag(1200)
        }
        .pickerStyle(.segmented)
        Toggle("Loop", isOn: $viewModel.gifLoop)
    }

    private var footer: some View {
        HStack {
            // A GIF has no target bitrate to estimate from.
            if !viewModel.isGIFPreset {
                Text("Estimated size: \(viewModel.estimatedFileSize)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Spacer()
            exportButton
        }
        .padding(.horizontal, Spacing.xl)
        .padding(.vertical, Spacing.md)
    }

    private var exportButton: some View {
        Button("Export") {
            Task {
                await viewModel.startExport()
            }
        }
        .buttonStyle(.borderedProminent)
        .keyboardShortcut(.defaultAction) // ⌘↵ triggers Export in the dialog
        .disabled(!viewModel.canExport)
    }

    // MARK: - Progress Content

    private var progressContent: some View {
        VStack(spacing: 24) {
            VStack(spacing: 16) {
                Image(systemName: "square.and.arrow.up.circle.fill")
                    .font(.system(size: 64))
                    .foregroundStyle(viewModel.progressColor)

                Text(viewModel.progressTitle)
                    .font(.title2)
                    .fontWeight(.medium)

                Text(viewModel.progressMessage)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            VStack(spacing: 12) {
                ProgressView(value: viewModel.progress)

                HStack {
                    Text("\(viewModel.progressPercentage)%")
                    Spacer()
                    if let remaining = viewModel.estimatedTimeRemaining {
                        Text("About \(remaining)")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            }
            .padding(.horizontal, 40)

            if let tempURL = viewModel.temporaryExportURL, viewModel.exportState == .completed {
                HStack(spacing: 10) {
                    Button("Show in Finder") {
                        viewModel.revealExportInFinder()
                    }
                    .buttonStyle(.bordered)

                    Button("Play Video") {
                        LogDebug(.export, "Opening exported file: \(viewModel.exportResult?.path ?? tempURL.path)")
                        NSWorkspace.shared.open(viewModel.exportResult ?? tempURL)
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                }
                .font(.caption)
            }

            Spacer()
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
