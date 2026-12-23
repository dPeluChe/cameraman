//
//  MCPTools.swift
//  cameraman-mcp
//
//  Tool dispatch and shared helpers (the catalog lives in MCPCatalog.swift). Every editing tool follows the same shape:
//  load the project via ProjectLibrary, run the operation through EditorModel
//  (the app's own non-destructive editing logic), then persist. This guarantees
//  the MCP edits and the GUI edits behave identically.
//

import Foundation
import EngineKit

/// A tool failure with a human-readable message surfaced back to the model.
struct MCPToolError: Error {
    let message: String
    init(_ message: String) { self.message = message }
}

final class MCPTools {

    let overlayEngine = OverlayEngine()

    /// Told after every persisted edit, so a host app can refresh an open editor
    /// instead of letting its next autosave overwrite the change with a stale copy.
    private let onProjectChanged: (@Sendable (UUID) -> Void)?

    /// Awaited before an edit loads the project from disk, so a host can pause its own editor and
    /// flush unsaved work first; the agent then starts from what the user last wrote.
    private let onProjectWillChange: (@Sendable (UUID) async -> Void)?

    /// What `tools/list` advertises: the rendering tools only where they can run.
    var listedCatalog: [[String: Any]] {
        supportsRendering ? Self.catalog : Self.catalog.filter { !Self.renderingTools.contains($0["name"] as? String ?? "") }
    }

    private static let renderingTools: Set<String> = ["add_motion", "update_motion", "add_music", "update_music"]

    /// True when the host has a window server to render motions and music (the app, not the CLI).
    let supportsRendering: Bool

    init(supportsRendering: Bool = false,
         onProjectChanged: (@Sendable (UUID) -> Void)? = nil,
         onProjectWillChange: (@Sendable (UUID) async -> Void)? = nil) {
        self.supportsRendering = supportsRendering
        self.onProjectChanged = onProjectChanged
        self.onProjectWillChange = onProjectWillChange
    }

    /// In-flight recording started via `start_recording`, finalized by
    /// `stop_recording`. Only one recording at a time (the engine enforces this).
    private var activeRecording: (session: Recorder.RecordingSession, outputURL: URL)?

    // MARK: - Dispatch

    func execute(name: String, arguments: [String: Any]) async throws -> String {
        if Self.renderingTools.contains(name), !supportsRendering {
            throw MCPToolError("\(name) renders inside the Cameraman app. Turn on the MCP server in the app (Preferences → Developer) and connect to it.")
        }
        switch name {
        case "list_projects":        return try await listProjects(arguments)
        case "create_empty_project": return try await createEmptyProject(arguments)
        case "start_recording":      return try await startRecording(arguments)
        case "stop_recording":       return try await stopRecording(arguments)
        case "get_project":          return try await getProject(arguments)
        case "delete_project":       return try await deleteProject(arguments)
        // Clips
        case "add_clip":             return try await addClip(arguments)
        case "add_motion":           return try await addMotion(arguments)
        case "update_motion":        return try await updateMotion(arguments)
        case "add_music":            return try await addMusic(arguments)
        case "update_music":         return try await updateMusic(arguments)
        case "split_clip":           return try await splitClip(arguments)
        case "delete_clip":          return try await deleteClip(arguments)
        case "edit_clip":            return try await editClip(arguments)
        case "delete_range":         return try await deleteRange(arguments)
        case "add_adjustment":       return try await addAdjustment(arguments)
        case "update_adjustment":    return try await updateAdjustment(arguments)
        case "remove_adjustment":    return try await removeAdjustment(arguments)
        case "clear_adjustments":    return try await clearAdjustments(arguments)
        // Tracks
        case "add_track":            return try await addTrack(arguments)
        case "remove_track":         return try await removeTrack(arguments)
        case "move_video_track":     return try await moveVideoTrack(arguments)
        case "set_track":            return try await setTrack(arguments)
        // Delivery
        case "export_project":       return try await exportProject(arguments)
        case "get_job_status":       return try await getJobStatus(arguments)
        case "cancel_job":           return try await cancelJob(arguments)
        case "transcribe_project":   return try await transcribeProject(arguments)
        case "get_captions":         return try await getCaptions(arguments)
        case "add_subtitles":        return try await addSubtitles(arguments)
        // Canvas
        case "set_canvas_layout":    return try await setCanvasLayout(arguments)
        case "set_background":       return try await setBackground(arguments)
        // Overlays
        case "add_overlay":          return try await edited(arguments) { try await addOverlay(arguments) }
        case "update_overlay":       return try await edited(arguments) { try await updateOverlay(arguments) }
        case "delete_overlay":       return try await edited(arguments) { try await deleteOverlay(arguments) }
        // Library / metadata
        case "duplicate_project":    return try await duplicateProject(arguments)
        case "update_project":       return try await edited(arguments) { try await updateProject(arguments) }
        case "merge_projects":       return try await mergeProjects(arguments)
        case "export_bundle":        return try await exportBundle(arguments)
        case "import_bundle":        return try await importBundle(arguments)
        case "suggest_silence_edits": return try await suggestSilenceEdits(arguments)
        case "suggest_chapters":     return try await suggestChapters(arguments)
        default:
            throw MCPToolError("Unknown tool: \(name)")
        }
    }

    // MARK: - Projects

    private func listProjects(_ args: [String: Any]) async throws -> String {
        if let query = args.optStr("query"), !query.isEmpty {
            let matchAll = args.optBool("matchAllTerms") ?? false
            return try jsonText(try await ProjectLibrary.shared.searchProjects(searchText: query, matchAllTerms: matchAll))
        }
        return try jsonText(try await ProjectLibrary.shared.listProjects())
    }

    private func getProject(_ args: [String: Any]) async throws -> String {
        let project = try await loadProject(args)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let object = try JSONSerialization.jsonObject(with: try encoder.encode(project))
        let includeSubtitles = args.optStrArray("include")?.contains("subtitles") ?? false
        guard let dict = object as? [String: Any] else { throw MCPToolError("Unexpected project encoding") }
        return try json(Self.trimmedProject(dict, includeSubtitles: includeSubtitles))
    }

    /// Subtitle cues are full overlays, so they grow with talk length and dwarf everything else.
    /// Off by default; the count says whether there are any. (The transcript is a separate file:
    /// use get_captions.)
    static func trimmedProject(_ project: [String: Any], includeSubtitles: Bool) -> [String: Any] {
        var out = project
        guard !includeSubtitles else { return out }
        out["subtitleCount"] = (project["subtitles"] as? [Any])?.count ?? 0
        out.removeValue(forKey: "subtitles")
        return out
    }

    // MARK: - Create / record

    private func createEmptyProject(_ args: [String: Any]) async throws -> String {
        let name = args.optStr("name")
        let projectId = try await ProjectLibrary.shared.createEmptyProject(name: name, tags: args.optStrArray("tags"))
        return "Created empty project \(projectId.uuidString)"
    }

    /// Begin a screen recording of the main display. Returns immediately; call
    /// `stop_recording` to finalize it into a project. Requires Screen Recording
    /// (and Microphone, if requested) permission for the host process.
    private func startRecording(_ args: [String: Any]) async throws -> String {
        guard activeRecording == nil else {
            throw MCPToolError("A recording is already in progress; call stop_recording first")
        }
        let captureSystemAudio = args.optBool("captureSystemAudio") ?? true
        let captureMic = args.optBool("captureMicAudio") ?? false

        let displays = try await SourceSelector.shared.listDisplays()
        guard let display = displays.first else {
            throw MCPToolError("No displays available to record")
        }

        let screenConfig = CaptureEngine.CaptureConfiguration(
            sourceType: .display,
            display: display,
            captureSystemAudio: captureSystemAudio
        )
        let config = Recorder.RecordingConfiguration(
            screenConfig: screenConfig,
            cameraConfig: nil,
            captureMicAudio: captureMic,
            captureTelemetry: true
        )
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("CameramanMCP", isDirectory: true)
            .appendingPathComponent("recording_\(UUID().uuidString)", isDirectory: true)

        let session = try await Recorder.shared.startRecording(config: config, outputURL: outputURL)
        activeRecording = (session, outputURL)
        return "Recording started (display \(display.id)). Call stop_recording to finish."
    }

    /// Stop the in-flight recording and create a project from it.
    private func stopRecording(_ args: [String: Any]) async throws -> String {
        guard let active = activeRecording else {
            throw MCPToolError("No recording in progress")
        }
        let result = try await Recorder.shared.stopRecording(session: active.session)
        activeRecording = nil

        let name = args.optStr("name")
        let tags = (args["tags"] as? [Any])?.compactMap { $0 as? String }
        let projectId = try await ProjectLibrary.shared.createProject(from: result, name: name, tags: tags)
        return "Recording stopped (\(String(format: "%.1f", result.duration))s) -> project \(projectId.uuidString)"
    }

    // MARK: - Cut / split / delete

    private func splitClip(_ args: [String: Any]) async throws -> String {
        let trackId = try args.uuid("trackId")
        let clipId = try args.str("clipId")
        let at = try args.num("atTime")
        let project = try await mutate(args) { editor in
            await editor.splitClip(clipId: clipId, inTrackId: trackId, at: at)
        }
        // Both halves get new ids; naming them saves the agent a get_project per cut.
        let clips = project.timeline.tracks.first { $0.id == trackId }?.clips ?? []
        let halves = [clips.first { abs($0.timelineOut - at) < 0.001 }, clips.first { abs($0.timelineIn - at) < 0.001 }]
        return try summary("Split clip \(clipId) at \(at)s", project,
                           extra: ["leftClipId": halves[0]?.id ?? NSNull(), "rightClipId": halves[1]?.id ?? NSNull()])
    }

    private func deleteClip(_ args: [String: Any]) async throws -> String {
        let trackId = try args.uuid("trackId")
        let clipId = try args.str("clipId")
        let project = try await mutate(args) { editor in
            await editor.removeClip(clipId: clipId, fromTrackId: trackId)
        }
        return try summary("Removed clip \(clipId)", project)
    }

    /// Load the project and locate a (track, clip) pair, with clear errors if
    /// either is missing. Shared by tools that must read the clip's current
    /// state before editing (edit_clip trim, update_adjustment).
    func resolveClip(_ args: [String: Any]) async throws
        -> (project: Project, track: Project.TimelineTrack, clip: Project.TimelineClip) {
        let trackId = try args.uuid("trackId")
        let clipId = try args.str("clipId")
        let project = try await loadProject(args)
        guard let track = project.timeline.tracks.first(where: { $0.id == trackId }) else {
            throw MCPToolError("Track \(trackId) not found")
        }
        guard let clip = track.clips.first(where: { $0.id == clipId }) else {
            throw MCPToolError("Clip \(clipId) not found on track \(trackId)")
        }
        return (project, track, clip)
    }

    // MARK: - Effects / adjustments

    private func addAdjustment(_ args: [String: Any]) async throws -> String {
        let trackId = try args.uuid("trackId")
        let clipId = try args.str("clipId")
        let kindRaw = try args.str("kind")
        guard Self.knownAdjustmentKinds.contains(kindRaw) else {
            throw MCPToolError("Unknown adjustment kind '\(kindRaw)'. Valid kinds: \(Self.knownAdjustmentKinds.sorted().joined(separator: ", "))")
        }
        let kind = Project.AdjustmentKind(rawValue: kindRaw)
        let target = Project.AdjustmentTarget(rawValue: args.optStr("target") ?? "frame") ?? .frame
        let parameters = args.doubleDict("parameters")
        let adjustment = Project.Adjustment(
            kind: kind, target: target, parameters: parameters,
            start: args.optNum("start"), end: args.optNum("end")
        )
        let project = try await mutate(args) { editor in
            await editor.addAdjustment(adjustment, toClipId: clipId, inTrackId: trackId)
        }
        return try summary("Added \(kind.rawValue) adjustment (\(target.rawValue)) [id=\(adjustment.id)]", project)
    }

    private func removeAdjustment(_ args: [String: Any]) async throws -> String {
        let trackId = try args.uuid("trackId")
        let clipId = try args.str("clipId")
        let adjustmentId = try args.uuid("adjustmentId")
        let project = try await mutate(args) { editor in
            await editor.removeAdjustment(adjustmentId, fromClipId: clipId, inTrackId: trackId)
        }
        return try summary("Removed adjustment \(adjustmentId)", project)
    }

    // MARK: - Shared helpers

    /// Load → edit → persist, returning the updated project.
    func mutate(_ args: [String: Any], _ op: (EditorModel) async -> EditorResult) async throws -> Project {
        let project = try await loadForEdit(args)
        let editor = EditorModel(project: project)
        let result = await op(editor)
        guard let updated = result.getProject() else {
            throw MCPToolError(describe(result))
        }
        try await persist(updated)
        return updated
    }

    /// The one write path for edits: persist, then announce.
    func persist(_ project: Project) async throws {
        try await ProjectLibrary.shared.updateProject(project)
        onProjectChanged?(project.projectId)
    }

    /// Recognized visual/audio adjustment kinds — derived from EngineKit so app,
    /// renderer and MCP stay in sync (see `Project.AdjustmentKind.allBuiltIn`).
    static let knownAdjustmentKinds: Set<String> = Set(Project.AdjustmentKind.allBuiltIn.map(\.rawValue))

    private func deleteProject(_ args: [String: Any]) async throws -> String {
        let projectId = try args.uuid("projectId")
        try await ProjectLibrary.shared.deleteProject(projectId: projectId)
        return "Moved project \(projectId) to the Trash"
    }

    /// Validate an external media file exists, copy it into the project's
    /// assets/ folder, and return the project-relative path the compositor
    /// resolves at render time. Prevents phantom clips and makes the media
    /// actually render (mirrors the app's import).
    func stageAsset(_ sourcePath: String, projectId: UUID) async throws -> String {
        let dir = try await ProjectLibrary.shared.getProjectDirectory(projectId: projectId)
        // Video and audio macOS can't open come in converted (MediaConverter); the rest is copied.
        return try await ProjectLibrary.stageMedia(from: URL(fileURLWithPath: sourcePath), intoProjectDirectory: dir)
    }

    /// For tools that write through another engine (overlays, metadata) instead of
    /// `mutate`: same before/after announcements, so the host sees every kind of edit.
    func edited(_ args: [String: Any], _ body: () async throws -> String) async throws -> String {
        let projectId = try args.uuid("projectId")
        await onProjectWillChange?(projectId)
        let result = try await body()
        onProjectChanged?(projectId)
        return result
    }

    /// Like `loadProject`, for callers that will write the result back.
    func loadForEdit(_ args: [String: Any]) async throws -> Project {
        await onProjectWillChange?(try args.uuid("projectId"))
        return try await loadProject(args)
    }

    func loadProject(_ args: [String: Any]) async throws -> Project {
        let projectId = try args.uuid("projectId")
        return try await ProjectLibrary.shared.getProject(projectId: projectId)
    }

    private func describe(_ result: EditorResult) -> String {
        if case .failure(let error) = result {
            return error.localizedDescription
        }
        return "Editing operation failed"
    }

    /// A short confirmation plus a compact timeline snapshot so callers can chain
    /// follow-up edits without a separate get_project round-trip.
    /// The ids of a clip just added, for the reply.
    static func clipIds(_ added: EditorResultInfo?) -> [String: Any] {
        guard case .clipAdded(let clipId, let trackId)? = added else { return [:] }
        return ["clipId": clipId, "trackId": trackId.uuidString]
    }

    func summary(_ message: String, _ project: Project, extra: [String: Any] = [:]) throws -> String {
        let tracks: [[String: Any]] = project.timeline.tracks.map { track in
            var entry: [String: Any] = [
                "id": track.id.uuidString,
                "type": track.type.rawValue,
                "name": track.name,
                "isMuted": track.isMuted,
                "clips": track.clips.map { clip -> [String: Any] in
                    var entry: [String: Any] = [
                        "id": clip.id,
                        "timelineIn": clip.timelineIn,
                        "timelineOut": clip.timelineOut,
                        "adjustments": (clip.adjustments ?? []).count
                    ]
                    if let position = clip.position { entry["position"] = Self.area(position) }
                    if case .recording(let ref) = clip.content, let camera = ref.cameraPosition {
                        entry["camera"] = Self.area(Project.MediaPosition(x: camera.x, y: camera.y, w: camera.w, h: camera.h))
                    }
                    return entry
                }
            ]
            if track.belowCamera == true { entry["belowCamera"] = true }
            if let ducking = track.duckingLevel { entry["ducking"] = ducking }
            return entry
        }
        let payload: [String: Any] = [
            "message": message,
            "projectId": project.projectId.uuidString,
            "duration": project.timeline.duration,
            "tracks": tracks
        ]
        return try json(payload.merging(extra) { $1 })
    }

    static func area(_ position: Project.MediaPosition) -> [String: Double] {
        let rounded = { (value: Double) in (value * 1000).rounded() / 1000 }
        return ["x": rounded(position.x), "y": rounded(position.y), "w": rounded(position.w), "h": rounded(position.h)]
    }

    /// Text tools, plus those that answer with more than a string.
    func content(name: String, arguments: [String: Any]) async throws -> [[String: Any]] {
        switch name {
        case "preview_frame": return try await previewFrame(arguments)
        default: return [["type": "text", "text": try await execute(name: name, arguments: arguments)]]
        }
    }

    /// Run edit steps in order. The first failure wins, so a later success cannot mask it
    /// and the caller never persists a half-applied multi-field edit.
    func runSteps(_ steps: [() async -> EditorResult]) async -> EditorResult? {
        var last: EditorResult?
        for step in steps {
            let result = await step()
            if case .failure = result { return result }
            last = result
        }
        return last
    }

    func json(_ object: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    func jsonText<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder()
        // Compact: pretty-printing costs about a third more tokens on a large project.
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(value)
        return String(data: data, encoding: .utf8) ?? "{}"
    }
}

// MARK: - Argument parsing

extension Dictionary where Key == String, Value == Any {
    func str(_ key: String) throws -> String {
        guard let value = self[key] as? String else { throw MCPToolError("Missing string argument '\(key)'") }
        return value
    }

    func optStr(_ key: String) -> String? { self[key] as? String }
    func optStrArray(_ key: String) -> [String]? { (self[key] as? [Any])?.compactMap { $0 as? String } }

    func num(_ key: String) throws -> Double {
        if let d = self[key] as? Double { return d }
        if let i = self[key] as? Int { return Double(i) }
        if let s = self[key] as? String, let d = Double(s) { return d }
        throw MCPToolError("Missing number argument '\(key)'")
    }

    func optNum(_ key: String) -> Double? {
        if let d = self[key] as? Double { return d }
        if let i = self[key] as? Int { return Double(i) }
        if let s = self[key] as? String, let d = Double(s) { return d }
        return nil
    }

    func bool(_ key: String) throws -> Bool {
        if let b = self[key] as? Bool { return b }
        if let i = self[key] as? Int { return i != 0 }
        throw MCPToolError("Missing boolean argument '\(key)'")
    }

    func uuid(_ key: String) throws -> UUID {
        let raw = try str(key)
        guard let id = UUID(uuidString: raw) else { throw MCPToolError("Invalid UUID for '\(key)': \(raw)") }
        return id
    }

    func optUUID(_ key: String) -> UUID? {
        guard let raw = self[key] as? String else { return nil }
        return UUID(uuidString: raw)
    }

    func optBool(_ key: String) -> Bool? {
        if let b = self[key] as? Bool { return b }
        if let i = self[key] as? Int { return i != 0 }
        return nil
    }

    /// Coerce a nested object into `[String: Double]` (effect parameters).
    func doubleDict(_ key: String) -> [String: Double] {
        guard let raw = self[key] as? [String: Any] else { return [:] }
        var out: [String: Double] = [:]
        for (k, v) in raw {
            if let d = v as? Double { out[k] = d }
            else if let i = v as? Int { out[k] = Double(i) }
            else if let s = v as? String, let d = Double(s) { out[k] = d }
        }
        return out
    }
}
