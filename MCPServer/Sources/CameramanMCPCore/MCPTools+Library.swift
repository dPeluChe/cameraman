//
//  MCPTools+Library.swift
//  cameraman-mcp
//
//  Project management/metadata (duplicate, update, merge, bundle
//  import/export) and local AI suggestions (silence edits, chapters). These wrap
//  ProjectLibrary / AIService directly — no timeline mutation.
//

import Foundation
import EngineKit

extension MCPTools {

    // MARK: - Duplicate / rename / tags

    func duplicateProject(_ args: [String: Any]) async throws -> String {
        let projectId = try args.uuid("projectId")
        let newId = try await ProjectLibrary.shared.duplicateProject(projectId: projectId)
        return "Duplicated project \(projectId) -> \(newId.uuidString)"
    }

    func updateProject(_ args: [String: Any]) async throws -> String {
        let projectId = try args.uuid("projectId")
        let name = args.optStr("name")
        let tags = args.optStrArray("tags")
        let voiceIsolation = args.optBool("voiceIsolation")
        guard name != nil || tags != nil || voiceIsolation != nil else {
            throw MCPToolError("Pass name, tags and/or voiceIsolation.")
        }
        if let name { try await ProjectLibrary.shared.renameProject(projectId: projectId, to: name) }
        if let tags { try await ProjectLibrary.shared.setTags(projectId: projectId, tags: tags) }
        if let voiceIsolation {
            if voiceIsolation {
                let project = try await loadProject(args)
                let directory = try await ProjectLibrary.shared.getProjectDirectory(projectId: projectId)
                try await VoiceIsolation.prepare(for: project, in: directory)
            }
            _ = try await mutate(args) { await $0.setMicVoiceIsolation(voiceIsolation) }
        }
        return "Updated project \(projectId)"
    }

    // MARK: - Merge / bundles

    func mergeProjects(_ args: [String: Any]) async throws -> String {
        let firstId = try args.uuid("firstId")
        let secondId = try args.uuid("secondId")
        let name = args.optStr("name")
        let newId = try await ProjectLibrary.shared.mergeProjects(firstId, secondId, name: name)
        return "Merged \(firstId) + \(secondId) -> \(newId.uuidString)"
    }

    func exportBundle(_ args: [String: Any]) async throws -> String {
        let projectId = try args.uuid("projectId")
        let folder = try args.str("destinationFolder")
        let url = try await ProjectLibrary.shared.exportProjectBundle(
            projectId: projectId,
            to: URL(fileURLWithPath: folder, isDirectory: true)
        )
        return "Exported bundle to \(url.path)"
    }

    func importBundle(_ args: [String: Any]) async throws -> String {
        let path = try args.str("bundlePath")
        let newId = try await ProjectLibrary.shared.importProjectBundle(
            from: URL(fileURLWithPath: path)
        )
        return "Imported bundle -> project \(newId.uuidString)"
    }

    // MARK: - Local AI suggestions (async jobs)

    func suggestSilenceEdits(_ args: [String: Any]) async throws -> String {
        let projectId = try args.uuid("projectId")
        let ai = try await ProjectLibrary.shared.getAIService()
        let jobId = try await ai.suggestSilenceEdits(projectId: projectId)
        return try startedJob(jobId, "Analyzing audio for silence on-device. Poll get_job_status until success.")
    }

    func suggestChapters(_ args: [String: Any]) async throws -> String {
        let projectId = try args.uuid("projectId")
        let ai = try await ProjectLibrary.shared.getAIService()
        let jobId = try await ai.suggestChapters(projectId: projectId)
        return try startedJob(jobId,
            "Suggesting chapters from the transcript on-device. Poll get_job_status until success. (Run transcribe_project first.)")
    }
}
