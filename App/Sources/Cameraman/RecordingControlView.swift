//
//  RecordingControlView.swift
//  App
//
//  Unified recording window: 2-step flow (select source → configure & record).
//

import SwiftUI
import EngineKit

enum WindowID {
    static let mainEditor = "main-editor"
    static let recordingControls = "recording-controls"
}

struct RecordingControlView: View {
    @StateObject var viewModel = RecordingControlViewModel()
    @StateObject private var sourceViewModel = SourceSelectorViewModel()
    @ObservedObject private var recordingState = RecordingStateManager.shared
    @Environment(\.openWindow) private var openWindow
    @Environment(\.scenePhase) private var scenePhase

    @State var selectedSource: RecordingSourceSelectorView.CaptureSource?
    @State private var showTeleprompter = false

    private var isSourceSelected: Bool { selectedSource != nil }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                header
                Divider().opacity(0.3)

                if viewModel.isRecording {
                    ScrollView { recordingView.padding(20) }
            } else if !viewModel.allRequiredPermissionsGranted {
                ScrollView { RecordingPermissionsGateView(viewModel: viewModel).padding(20) }
            } else if isSourceSelected {
                ScrollView { configureView.padding(20) }
            } else {
                ScrollView { sourcePickerView.padding(20) }
            }
        }
        }
        .frame(width: 420, height: 500)
        .background(Color(NSColor.windowBackgroundColor))
        .onAppear {
            RecordingStateManager.shared.viewModel = viewModel
            Task { await viewModel.refreshPermissions() }
            Task { await sourceViewModel.loadSources(for: .display) }
        }
        .onChangeCompat(of: scenePhase) { phase in
            // Re-check when returning from System Settings so granting reflects without manual refresh.
            if phase == .active { Task { await viewModel.refreshPermissions() } }
        }
        .onChangeCompat(of: showTeleprompter) { show in
            if show {
                TeleprompterWindowController.shared.show()
            } else {
                TeleprompterWindowController.shared.hide()
            }
        }
        .onDisappear {
            TeleprompterWindowController.shared.hide()
            // Closing without recording must not send the next New Recording into that project.
            if !viewModel.isRecording && !viewModel.isStarting {
                recordingState.targetProjectId = nil
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .openProject)) { _ in
            // Window scene is single-instance: openWindow brings existing to front or recreates it
            openWindow(id: WindowID.mainEditor)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                NSApp.activate(ignoringOtherApps: true)
            }
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 12) {
            if viewModel.isRecording {
                Label("Recording", systemImage: "record.circle.fill")
                    .font(.headline)
                    .foregroundStyle(.red)
            } else if recordingState.targetProjectId != nil {
                Label("Record New Take", systemImage: "plus.square.fill.on.square.fill")
                    .font(.headline)
                    .foregroundStyle(.orange)
            } else {
                Label("Recording", systemImage: "record.circle")
                    .font(.headline)
            }

            Spacer()

            Button {
                DiagnosticsWindowController.shared.show()
            } label: {
                Image(systemName: "ladybug")
                    .font(.caption)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Report a Bug")

            Button {
                openWindow(id: WindowID.mainEditor)
                NSApp.activate(ignoringOtherApps: true)
            } label: {
                Label("Projects", systemImage: "rectangle.stack")
                    .font(.caption)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, Spacing.xl)
        .padding(.vertical, Spacing.md)
        .background(Color(NSColor.controlBackgroundColor))
    }

    // MARK: - Step 1: Source Picker (extracted to RecordingControlView+SourcePicker.swift)

    private var sourcePickerView: some View {
        SourcePickerView(sourceViewModel: sourceViewModel) { source in
            selectSource(source)
        }
    }

    // MARK: - Step 2: Configure & Record

    private var configureView: some View {
        VStack(spacing: 16) {
            // Step indicator
            HStack {
                Text("Step 2")
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(.green)
                Text("Configure and record")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }

            // Selected source summary
            if let source = selectedSource {
                sourceSummary(source)
            }

            // Options
            VStack(spacing: 8) {
                ToggleRow(icon: "video.fill", title: "Camera", isOn: $viewModel.includeCamera, offIcon: "video.slash.fill",
                          devices: viewModel.cameras.map { ($0.id, $0.name) }, selection: $viewModel.selectedCameraID)
                ToggleRow(icon: "mic.fill", title: "Microphone", isOn: $viewModel.includeMicrophone, offIcon: "mic.slash.fill",
                          devices: viewModel.microphones.map { ($0.id, $0.name) }, selection: $viewModel.selectedMicrophoneID)
                ToggleRow(icon: "speaker.wave.2.fill", title: "System Audio", isOn: $viewModel.includeSystemAudio, offIcon: "speaker.slash.fill")
                ToggleRow(icon: "cursorarrow.slash", title: "Hide Cursor", isOn: $viewModel.hideSystemCursor, offIcon: "cursorarrow")
                if viewModel.supportsLiveAnnotations {
                    ToggleRow(icon: "pencil.and.scribble", title: "Draw on screen", isOn: $viewModel.liveAnnotations, offIcon: "pencil.slash")
                }
                Divider().opacity(0.3)
                ToggleRow(icon: "text.justify.leading", title: "Teleprompter", isOn: $showTeleprompter, offIcon: "text.justify.leading")
                Divider().opacity(0.3)
                qualityRow
                countdownRow
                if viewModel.selectedDisplaySource != nil {
                    captureAreaRow
                }
            }
            .sectionCard(padding: Spacing.md)

            // Record button
            Button {
                startRecording()
            } label: {
                HStack {
                    Image(systemName: "record.circle.fill")
                        .font(.system(size: 18))
                    Text("Start Recording")
                        .font(.system(size: 15, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(
                    LinearGradient(colors: [.red, .red.opacity(0.8)], startPoint: .top, endPoint: .bottom)
                )
                .foregroundStyle(.white)
                .cornerRadius(Radius.medium)
            }
            .buttonStyle(.plain)
            .disabled(viewModel.isStarting)

            // Hotkey hints
            hotkeyHints
        }
        // Camera/mic permission is already guaranteed by the Step 0 gate before this view.
    }


    // MARK: - Quality & Area Rows (extracted to RecordingControlView+Configure.swift)

    private var qualityRow: some View {
        RecordingQualityRow(recordingQuality: $viewModel.recordingQuality)
    }

    private var countdownRow: some View {
        RecordingCountdownRow(seconds: $viewModel.countdownSeconds)
    }

    private var captureAreaRow: some View {
        CaptureAreaRow(
            selectedArea: $viewModel.selectedArea,
            selectedDisplaySource: viewModel.selectedDisplaySource,
            onAreaSelected: { rect in
                viewModel.selectedArea = rect
            }
        )
    }


    // MARK: - Start and stop

    private func startRecording() {
        Task {
            await viewModel.startRecording()
            if showTeleprompter, viewModel.isRecording {
                TeleprompterWindowController.shared.viewModel.play()
            }
        }
    }

    func stopAndCleanup() {
        AreaHighlightController.shared.hide()
        Task {
            await viewModel.stopRecording()
            TeleprompterWindowController.shared.viewModel.pause()
        }
    }

    // MARK: - Helpers

    private func selectSource(_ source: RecordingSourceSelectorView.CaptureSource) {
        selectedSource = source
        AreaHighlightController.shared.hide()
        Task { await viewModel.configureSource(source) }
    }

}
