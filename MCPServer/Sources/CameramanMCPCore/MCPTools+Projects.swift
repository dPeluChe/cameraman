//
//  MCPTools+Projects.swift
//  cameraman-mcp
//
//  Project listing, creation, recording and deletion tools.
//

import Foundation
import EngineKit

extension MCPTools {
    // MARK: - Projects

    func listProjects(_ args: [String: Any]) async throws -> String {
        if let query = args.optStr("query"), !query.isEmpty {
            let matchAll = args.optBool("matchAllTerms") ?? false
            return try jsonText(try await ProjectLibrary.shared.searchProjects(searchText: query, matchAllTerms: matchAll))
        }
        return try jsonText(try await ProjectLibrary.shared.listProjects())
    }

    func getProject(_ args: [String: Any]) async throws -> String {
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

    func createEmptyProject(_ args: [String: Any]) async throws -> String {
        let name = args.optStr("name")
        let projectId = try await ProjectLibrary.shared.createEmptyProject(name: name, tags: args.optStrArray("tags"))
        return "Created empty project \(projectId.uuidString)"
    }

    /// Begin a screen recording of the main display. Returns immediately; call
    /// `stop_recording` to finalize it into a project. Requires Screen Recording
    /// (and Microphone, if requested) permission for the host process.
    func startRecording(_ args: [String: Any]) async throws -> String {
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
    func stopRecording(_ args: [String: Any]) async throws -> String {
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

    func deleteProject(_ args: [String: Any]) async throws -> String {
        let projectId = try args.uuid("projectId")
        try await ProjectLibrary.shared.deleteProject(projectId: projectId)
        return "Moved project \(projectId) to the Trash"
    }
}
