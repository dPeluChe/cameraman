//
//  RecordingControlView+Sections.swift
//  App
//

import SwiftUI
import EngineKit

extension RecordingControlView {
    func sourceSummary(_ source: RecordingSourceSelectorView.CaptureSource) -> some View {
        HStack(spacing: 12) {
            sourceIcon(source)
                .font(.system(size: 18))
                .frame(width: 36, height: 36)
                .background(sourceColor(source).opacity(0.15))
                .cornerRadius(Radius.medium)

            VStack(alignment: .leading, spacing: 2) {
                Text(sourceName(source))
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                Text(sourceDetails(source))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Button("Change") {
                selectedSource = nil
            }
            .font(.caption)
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .sectionCard(padding: Spacing.md)
    }

    // MARK: - Recording View

    var recordingView: some View {
        VStack(spacing: 20) {
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(Color.red)
                        .frame(width: 10, height: 10)
                        .opacity(viewModel.isPaused ? 0.4 : 1.0)

                    Text(viewModel.isPaused ? "PAUSED" : "REC")
                        .font(.system(size: 14, weight: .bold, design: .monospaced))
                        .foregroundStyle(viewModel.isPaused ? .orange : .red)

                    Spacer()

                    Text(viewModel.elapsedTime)
                        .font(.system(size: 24, weight: .medium, design: .monospaced))
                }

                if let source = selectedSource {
                    HStack(spacing: 6) {
                        sourceIcon(source).font(.caption)
                        Text(sourceName(source))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                }
            }
            .sectionCard()

            if let warning = viewModel.micWarning {
                Label("\(warning). Check the input, or stop and choose another.", systemImage: "mic.slash.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .sectionCard(padding: Spacing.md)
            }

            if let notice = viewModel.cameraInterruptionNotice {
                Label(notice, systemImage: "video.slash.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .sectionCard(padding: Spacing.md)
            }

            HStack(spacing: 16) {
                Button {
                    Task { await viewModel.pauseResumeRecording() }
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: viewModel.isPaused ? "play.fill" : "pause.fill")
                            .font(.system(size: 20))
                        Text(viewModel.isPaused ? "Resume" : "Pause")
                            .font(.caption2)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Color(NSColor.controlBackgroundColor))
                    .cornerRadius(Radius.medium)
                }
                .buttonStyle(.plain)

                Button {
                    stopAndCleanup()
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 20))
                            .foregroundStyle(.red)
                        Text("Stop")
                            .font(.caption2)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Color(NSColor.controlBackgroundColor))
                    .cornerRadius(Radius.medium)
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 12) {
                if viewModel.includeCamera {
                    Label("Camera", systemImage: "video.fill").font(.caption2).foregroundStyle(.green)
                }
                if viewModel.includeMicrophone {
                    Label("Mic", systemImage: "mic.fill").font(.caption2).foregroundStyle(.orange)
                }
                if viewModel.includeSystemAudio {
                    Label("Audio", systemImage: "speaker.wave.2.fill").font(.caption2).foregroundStyle(.blue)
                }
                Spacer()
            }
            .padding(.horizontal, 4)
        }
    }

    // MARK: - Hotkey Hints

    var hotkeyHints: some View {
        HStack(spacing: 12) {
            hotkeyBadge("Shift+Cmd+R", "Start")
            hotkeyBadge("Shift+Cmd+Esc", "Stop")
            hotkeyBadge("Shift+Cmd+Space", "Pause")
        }
        .frame(maxWidth: .infinity)
    }

    func hotkeyBadge(_ key: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            Text(key)
                .font(.system(size: 9, design: .monospaced))
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(Color.secondary.opacity(0.15))
                .cornerRadius(3)
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
        }
    }

    func sourceIcon(_ source: RecordingSourceSelectorView.CaptureSource) -> some View {
        Group {
            switch source {
            case .display: Image(systemName: "display").foregroundStyle(.blue)
            case .window: Image(systemName: "rectangle.on.rectangle").foregroundStyle(.purple)
            case .application: Image(systemName: "app.fill").foregroundStyle(.green)
            }
        }
    }

    func sourceColor(_ source: RecordingSourceSelectorView.CaptureSource) -> Color {
        switch source {
        case .display: return .blue
        case .window: return .purple
        case .application: return .green
        }
    }

    func sourceName(_ source: RecordingSourceSelectorView.CaptureSource) -> String {
        switch source {
        case .display(let s): return s.name
        case .window(let s): return s.title
        case .application(let s): return s.name
        }
    }

    func sourceDetails(_ source: RecordingSourceSelectorView.CaptureSource) -> String {
        switch source {
        case .display(let s):
            var detail = "\(s.width)x\(s.height) \(Int(s.refreshRate))Hz"
            if s.isMain { detail += " Main" }
            return detail
        case .window(let s): return "\(s.applicationName) \(s.width)x\(s.height)"
        case .application(let s): return s.bundleIdentifier
        }
    }
}
