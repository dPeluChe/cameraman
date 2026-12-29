//
//  ProjectEditorPiPView.swift
//  App
//
//  Created by Ralphy on 2026-01-22.
//

import SwiftUI
import EngineKit
import CoreGraphics

struct PiPConfigurationView: View {
    @ObservedObject var editor: ProjectEditor
    var selectedSegmentId: String? = nil
    var playerViewModel: PreviewPlayerViewModel? = nil
    @State private var cornerSnapshot: Project?
    private let presetColumns = [GridItem(.adaptive(minimum: 52, maximum: 82), spacing: 6)]
    let shapeColumns = [GridItem(.adaptive(minimum: 44, maximum: 58), spacing: 6)]

    /// Whether we're editing a segment's camera override vs project camera
    private var isEditingSegment: Bool {
        guard let segId = selectedSegmentId else { return false }
        return editor.project.timeline.segments.first(where: { $0.id == segId })?.cameraPosition != nil
    }

    /// The active camera to display/edit. With no segment selected, a per-clip
    /// override (what the compositor actually renders) wins over the project
    /// camera — otherwise the canvas shows a position the video ignores.
    private var activeCamera: Project.Canvas.Layout.CameraPosition? {
        if let segId = selectedSegmentId,
           let segCam = editor.project.timeline.segments.first(where: { $0.id == segId })?.cameraPosition {
            return segCam
        }
        if let clipCam = editor.project.timeline.segments.compactMap(\.cameraPosition).first {
            return clipCam
        }
        return editor.project.canvas.layout.camera
    }

    /// Unified update: routes to segment or project camera. A project-wide edit
    /// clears per-clip overrides first — they shadow the project camera in the
    /// compositor, so leaving them would make the edit invisible.
    private func updateCamera(_ camera: Project.Canvas.Layout.CameraPosition, recordUndo: Bool = false) {
        Task {
            if let segId = selectedSegmentId {
                _ = await editor.updateSegmentCameraPosition(segmentId: segId, camera: camera)
            } else {
                let snapshot = editor.project
                await editor.clearPerClipCameraOverrides()
                if recordUndo {
                    _ = await editor.updateCameraPosition(camera, recordUndoFrom: snapshot)
                } else {
                    _ = await editor.updateCameraPosition(camera)
                }
            }
        }
    }

    /// Person cut-out for the camera layer. The source recording is never modified: this only changes
    /// how the camera is drawn, so "Off" gives the original back.
    private func backgroundBinding<V>(_ keyPath: WritableKeyPath<Project.CameraBackground, V>) -> Binding<V> {
        Binding(
            get: { editor.project.cameraBackground[keyPath: keyPath] },
            set: { value in
                var updated = editor.project.cameraBackground
                updated[keyPath: keyPath] = value
                Task { _ = await editor.setCameraBackground(updated) }
            }
        )
    }

    /// Copy the accessories, change them, commit through the editor.
    func updateAccessories(_ change: (inout Project.CameraAccessories) -> Void) {
        var updated = editor.project.cameraAccessories
        change(&updated)
        Task { _ = await editor.setCameraAccessories(updated) }
    }

    @ViewBuilder
    private var cameraBackgroundSection: some View {
        let current = editor.project.cameraBackground
        VStack(alignment: .leading, spacing: 8) {
            Text("Background")
                .font(.subheadline)

            Picker("", selection: backgroundBinding(\.mode)) {
                Text("Off").tag(Project.CameraBackground.Mode.off)
                Text("Blur").tag(Project.CameraBackground.Mode.blur)
                Text("Color").tag(Project.CameraBackground.Mode.color)
                Text("Remove").tag(Project.CameraBackground.Mode.remove)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if current.mode == .blur {
                HStack(spacing: 8) {
                    Text("Strength").font(.caption2).foregroundStyle(.secondary)
                    AdjustmentSlider(value: current.blurRadius, range: Project.CameraBackground.blurRange) {
                        backgroundBinding(\.blurRadius).wrappedValue = $0
                    }
                }
            }
            if current.mode == .color {
                SimpleColorPicker(hex: backgroundBinding(\.colorHex))
            }
            if current.isActive {
                Text("Keeps the person and replaces the rest. The original recording is untouched.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }


    var body: some View {
        if let camera = activeCamera {
            let format = editor.project.canvas.format
            let aspectRatio = Double(format.w) / Double(format.h)

            VStack(alignment: .leading, spacing: 12) {
                if selectedSegmentId != nil {
                    HStack {
                        Image(systemName: "camera.circle.fill")
                            .foregroundStyle(isEditingSegment ? .green : .orange)
                        Text(isEditingSegment ? "Segment camera (custom)" : "Segment camera (drag to customize)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                PiPCanvasEditor(
                    editor: editor,
                    camera: camera,
                    aspectRatio: aspectRatio,
                    selectedSegmentId: selectedSegmentId,
                    playerViewModel: playerViewModel
                )
                .frame(maxWidth: .infinity)
                .frame(height: 140)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Presets")
                        .font(.subheadline)

                    LazyVGrid(columns: presetColumns, alignment: .leading, spacing: 6) {
                        ForEach(PiPPreset.allCases, id: \.self) { preset in
                            Button(preset.rawValue) {
                                let updated = PiPLayoutHelper.presetPosition(preset, camera: camera)
                                updateCamera(updated, recordUndo: true)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Shape")
                        .font(.subheadline)

                    LazyVGrid(columns: shapeColumns, alignment: .leading, spacing: 6) {
                        ForEach(PiPMaskShape.allCases, id: \.self) { shape in
                            let isSelected = camera.maskShape == shape
                            Button {
                                var updated = camera
                                updated.maskShape = shape
                                updateCamera(updated, recordUndo: true)
                            } label: {
                                VStack(spacing: 2) {
                                    Image(systemName: shapeIcon(shape))
                                        .font(.system(size: 12))
                                    Text(shapeLabel(shape))
                                        .font(.system(size: 8))
                                }
                                .frame(maxWidth: .infinity, minHeight: 32)
                                .background(
                                    RoundedRectangle(cornerRadius: 5)
                                        .fill(isSelected ? Color.accentColor.opacity(0.2) : Color.primary.opacity(0.05))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 5)
                                        .stroke(isSelected ? Color.accentColor : Color.primary.opacity(0.1), lineWidth: isSelected ? 1.5 : 0.5)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                cameraBackgroundSection

                cameraAccessoriesSection

                VStack(alignment: .leading, spacing: 8) {
                    Text("Corner Radius")
                        .font(.subheadline)

                    Slider(
                        value: Binding(
                            get: { camera.cornerRadius },
                            set: { newValue in
                                var updated = camera
                                updated.cornerRadius = newValue
                                updateCamera(updated)
                            }
                        ),
                        in: 0...40,
                        onEditingChanged: { isEditing in
                            if isEditing {
                                cornerSnapshot = editor.project
                            } else if let currentCamera = activeCamera {
                                if let snapshot = cornerSnapshot {
                                    if isEditingSegment, let segId = selectedSegmentId {
                                        Task { _ = await editor.updateSegmentCameraPosition(segmentId: segId, camera: currentCamera) }
                                    } else {
                                        Task { _ = await editor.updateCameraPosition(currentCamera, recordUndoFrom: snapshot) }
                                    }
                                }
                                cornerSnapshot = nil
                            }
                        }
                    )
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Border")
                            .font(.subheadline)
                        Spacer()
                        Text(camera.borderWidth > 0 ? "\(Int(camera.borderWidth))px" : "Off")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    Slider(
                        value: Binding(
                            get: { camera.borderWidth },
                            set: { newValue in
                                var updated = camera
                                updated.borderWidth = newValue
                                updateCamera(updated)
                            }
                        ),
                        in: 0...8,
                        step: 0.5
                    )
                    .controlSize(.small)

                    if camera.borderWidth > 0 {
                        HStack(spacing: 6) {
                            ForEach(borderColorPresets, id: \.self) { hex in
                                let isSelected = camera.borderColor == hex
                                Button {
                                    var updated = camera
                                    updated.borderColor = hex
                                    updateCamera(updated, recordUndo: true)
                                } label: {
                                    RoundedRectangle(cornerRadius: 3)
                                        .fill(Color(hex: hex))
                                        .frame(width: 20, height: 20)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 3)
                                                .stroke(isSelected ? Color.accentColor : Color.primary.opacity(0.15), lineWidth: isSelected ? 2 : 0.5)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        } else {
            // The take has a camera but the layout hides it (fullscreen, or an agent split it into clips).
            VStack(alignment: .leading, spacing: 8) {
                Text("The current layout hides the camera.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Show Camera") {
                    Task { await editor.setLayoutPreset(.pip) }
                }
                .controlSize(.small)
            }
        }
    }

    private let borderColorPresets: [String] = [
        "#FFFFFF", "#000000", "#FF3B30", "#FF9500", "#FFCC00",
        "#34C759", "#007AFF", "#5856D6", "#AF52DE", "#FF2D55"
    ]

    private func shapeIcon(_ shape: PiPMaskShape) -> String {
        switch shape {
        case .none: return "rectangle"
        case .circle: return "circle"
        case .roundedRect: return "squareshape"
        case .capsule: return "capsule"
        }
    }

    private func shapeLabel(_ shape: PiPMaskShape) -> String {
        switch shape {
        case .none: return "Rect"
        case .circle: return "Circle"
        case .roundedRect: return "Round"
        case .capsule: return "Pill"
        }
    }
}
