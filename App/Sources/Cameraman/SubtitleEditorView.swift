//
//  SubtitleEditorView.swift
//  App
//
//  Right-panel editor for subtitles: show/hide, the style of all of them, and a list to edit
//  the text, color and timing of each. They come from the transcript, placed on the edited video.
//

import SwiftUI
import EngineKit

struct SubtitleEditorView: View {
    @ObservedObject var editor: ProjectEditor
    /// Seek callback so tapping a cue moves the playhead.
    var onSeek: ((TimeInterval) -> Void)? = nil
    /// Opens the transcript, which makes the cues.
    let onOpenTranscript: () -> Void

    @State private var draft: Project.SubtitleStyle?
    @State private var pendingStyle: Task<Void, Never>?
    @State private var message: String?

    private var style: Project.SubtitleStyle { draft ?? editor.project.subtitleStyle }

    var body: some View {
        let cues = editor.project.subtitles.sorted { $0.start < $1.start }
        VStack(alignment: .leading, spacing: 12) {
            if cues.isEmpty {
                emptyState
            } else {
                visibility
                if !editor.project.subtitlesHidden {
                    styleSection
                }
                Divider()
                cueListSection(cues)
            }
        }
        .onDisappear {
            // Closing the panel right after a change must not lose it.
            guard let draft, pendingStyle != nil else { return }
            pendingStyle?.cancel()
            Task { await editor.setSubtitleStyle(draft) }
        }
    }

    private var visibility: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Toggle("Show subtitles", isOn: Binding(
                get: { !editor.project.subtitlesHidden },
                set: { shown in Task { await editor.setSubtitlesHidden(!shown) } }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)
            .font(.caption)
            .help("Hiding keeps them in the project, and leaves them out of the preview and exports")

            Button(action: resync) {
                Label("Sync with the edit", systemImage: "arrow.triangle.2.circlepath")
                    .frame(maxWidth: .infinity)
            }
            .controlSize(.small)
            .help("Makes the subtitles again from the transcript, on the video as it is cut now. Replaces text and colors you changed here; ⌘Z brings them back.")

            if let message {
                Text(message)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Style

    private var styleSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Style for all")
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Reset") { change { $0 = .default } }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .disabled(style == .default)
            }

            colorRow("Text color", selection: Binding(
                get: { Color(hex: String(style.textColor.prefix(7))) },
                set: { color in change { $0.textColor = String((color.toHex() ?? "#FFFFFF").prefix(7)) } }
            ), supportsOpacity: false)

            sliderRow("Size", \.fontSize, in: 16...96) { String(format: "%.0f pt", $0) }
            sliderRow("Height", \.verticalPosition, in: 0...1) { String(format: "%.0f%%", $0 * 100) }
            sliderRow("Width", \.width, in: 0.2...1) { String(format: "%.0f%%", $0 * 100) }

            Toggle("Shadow", isOn: Binding(get: { style.shadow }, set: { on in change { $0.shadow = on } }))
                .toggleStyle(.switch)
                .controlSize(.mini)
                .font(.caption)

            Toggle("Background box", isOn: Binding(
                get: { style.backgroundColor != nil },
                set: { on in change { $0.backgroundColor = on ? "#000000B3" : nil } }
            ))
            .toggleStyle(.switch)
            .controlSize(.mini)
            .font(.caption)

            if let box = style.backgroundColor {
                colorRow("Box color", selection: Binding(
                    get: { Color(hex: box) },
                    set: { color in change { $0.backgroundColor = color.toHex() ?? box } }
                ), supportsOpacity: true)
            }
        }
    }

    /// Shows at once in the controls and reaches the video when the control rests: one undo step, not one per pixel dragged.
    private func change(_ edit: (inout Project.SubtitleStyle) -> Void) {
        var next = style
        edit(&next)
        guard next != style else { return }
        draft = next
        pendingStyle?.cancel()
        pendingStyle = Task {
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard !Task.isCancelled else { return }
            pendingStyle = nil
            await editor.setSubtitleStyle(next)
            // Back to the project's style, so undo shows here too.
            if draft == next { draft = nil }
        }
    }

    private func resync() {
        Task {
            guard let directory = try? await ProjectLibrary.shared.getProjectDirectory(projectId: editor.project.projectId),
                  let transcript = try? TranscriptionEngine.Transcript.load(fromProject: directory) else {
                message = "There is no transcript yet."
                onOpenTranscript()
                return
            }
            let count = await editor.generateSubtitles(from: transcript)
            message = count == 0 ? "Nothing is said in the video as it is cut now." : "\(count) subtitles, in sync with the edit."
        }
    }

    // MARK: - Cue list

    private func cueListSection(_ cues: [Project.Overlay]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("\(cues.count) subtitles")
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(.secondary)
                Spacer()
                addCueButton
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                Button(action: onOpenTranscript) {
                    Label("Transcript", systemImage: "text.quote")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .help("Open the transcript to edit it or create the subtitles again")
                Button(role: .destructive) {
                    Task { await editor.clearSubtitles() }
                } label: {
                    Label("Clear", systemImage: "trash")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .help("Remove all subtitles")
            }

            // Its own scroll area: a lazy list inside the panel's scroll still measures every row.
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(cues) { cue in
                        SubtitleCueRow(cue: cue, editor: editor, onSeek: onSeek)
                            .id(cue.id)
                        Divider()
                    }
                }
            }
            .frame(height: min(CGFloat(cues.count) * 56, 360))
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Button(action: onOpenTranscript) {
                PanelActionLabel("Generate Subtitles...", icon: "captions.bubble")
            }
            .buttonStyle(.borderedProminent)
            Text("Made on this Mac from what is said in the video.")
                .font(.caption2)
                .foregroundStyle(.secondary)
            addCueButton
                .controlSize(.small)
        }
    }

    private var addCueButton: some View {
        Button {
            let start = editor.project.subtitles.map(\.end).max() ?? 0
            Task { _ = await editor.addSubtitle(text: "New subtitle", start: start, end: start + 2) }
        } label: {
            Label("Add subtitle", systemImage: "plus")
        }
        .help("Add a subtitle after the last one")
    }

    // MARK: - Rows

    private func colorRow(_ title: String, selection: Binding<Color>, supportsOpacity: Bool) -> some View {
        HStack {
            Text(title).font(.caption)
            Spacer()
            ColorPicker(title, selection: selection, supportsOpacity: supportsOpacity)
                .labelsHidden()
        }
    }

    private func sliderRow(
        _ title: String,
        _ value: WritableKeyPath<Project.SubtitleStyle, Double>,
        in range: ClosedRange<Double>,
        display: (Double) -> String
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).font(.caption)
                Spacer()
                Text(display(style[keyPath: value]))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Slider(value: Binding(get: { style[keyPath: value] }, set: { new in change { $0[keyPath: value] = new } }), in: range)
        }
    }
}

/// One subtitle. The color panel opens on demand: a ColorPicker per row made the list slow to open.
private struct SubtitleCueRow: View {
    let cue: Project.Overlay
    let editor: ProjectEditor
    let onSeek: ((TimeInterval) -> Void)?

    @State private var text: String?
    @State private var showsColor = false
    @FocusState private var isEditing: Bool

    private var color: String { String((cue.style.color ?? "#FFFFFF").prefix(7)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Button { onSeek?(cue.start) } label: {
                    Text(String(format: "%02d:%02d", Int(cue.start) / 60, Int(cue.start) % 60))
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Go to this subtitle")

                Spacer()

                Button { showsColor = true } label: {
                    Circle()
                        .fill(Color(hex: color))
                        .overlay(Circle().strokeBorder(Color.primary.opacity(0.3)))
                        .frame(width: 12, height: 12)
                }
                .buttonStyle(.plain)
                .help("Color of this subtitle")
                .popover(isPresented: $showsColor) {
                    ColorPicker("Text color", selection: Binding(
                        get: { Color(hex: color) },
                        set: { new in
                            let hex = String((new.toHex() ?? "#FFFFFF").prefix(7))
                            Task { await editor.styleSubtitle(id: cue.id, textColor: hex) }
                        }
                    ), supportsOpacity: false)
                    .padding()
                }

                Button {
                    Task { await editor.deleteSubtitle(id: cue.id) }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Remove this subtitle")
            }

            TextField("Subtitle text", text: Binding(get: { text ?? cue.style.text ?? "" }, set: { text = $0 }))
                .textFieldStyle(.roundedBorder)
                .font(.caption)
                .focused($isEditing)
                .onSubmit(save)
                .onChangeCompat(of: isEditing) { editing in
                    if !editing { save() }
                }
        }
        .padding(.vertical, 4)
    }

    private func save() {
        guard let new = text else { return }
        text = nil
        guard new != cue.style.text else { return }
        Task { await editor.updateSubtitle(id: cue.id, text: new) }
    }
}
