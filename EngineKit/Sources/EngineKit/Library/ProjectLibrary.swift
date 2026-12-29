//
//  ProjectLibrary.swift
//  EngineKit
//
//  Created by Ralphy on 2026-01-18.
//

import Foundation

/// ProjectLibrary provides a high-level API for managing projects
public actor ProjectLibrary {
    /// Shared singleton instance — use this instead of creating new instances
    public static let shared = ProjectLibrary()

    /// Project store for persistence
    private let store: ProjectStore
    
    /// Shared job queue for background operations (single instance for all consumers)
    private let jobQueue: JobQueue

    /// Initialize a new ProjectLibrary
    /// - Parameter store: ProjectStore to use (defaults to shared)
    public init(store: ProjectStore = ProjectStore()) {
        self.store = store
        self.jobQueue = JobQueue()
    }

    /// List all projects with optional filtering and sorting
    /// - Parameters:
    ///   - filter: Optional filter to apply
    ///   - sort: Sort order (default: by updated date, newest first)
    ///   - offset: Pagination offset (default: 0)
    ///   - limit: Maximum number of results (default: no limit)
    /// - Returns: Array of project summaries
    public func listProjects(
        filter: ProjectFilter? = nil,
        sort: SortOption = .updatedAtDescending,
        offset: Int = 0,
        limit: Int? = nil
    ) async throws -> [ProjectSummary] {
        var projects = try await store.listProjects()

        // Apply filter
        if let filter = filter {
            projects = applyFilter(projects: projects, filter: filter)
        }

        // Apply sorting
        projects = sortProjects(projects: projects, sort: sort)

        // Apply pagination
        if offset > 0 || limit != nil {
            let start = offset
            let end = limit != nil ? offset + limit! : projects.count
            let safeEnd = min(end, projects.count)
            guard start < projects.count else {
                return []
            }
            projects = Array(projects[start..<safeEnd])
        }

        return projects
    }

    /// Count total projects matching a filter (ignores pagination)
    /// - Parameter filter: Optional filter to apply
    /// - Returns: Total count of matching projects
    public func countProjects(filter: ProjectFilter? = nil) async throws -> Int {
        let projects = try await store.listProjects()

        if let filter = filter {
            return applyFilter(projects: projects, filter: filter).count
        }

        return projects.count
    }

    /// Get all unique tags across all projects
    /// - Returns: Array of unique tags, sorted alphabetically
    public func getAllTags() async throws -> [String] {
        let projects = try await store.listProjects()
        let allTags = projects.flatMap { $0.tags }
        return Array(Set(allTags)).sorted()
    }

    /// Resolve the on-disk directory for a project.
    /// - Parameter projectId: Project identifier
    /// - Returns: Project directory URL
    public func getProjectDirectory(projectId: ProjectId) async throws -> URL {
        try await store.projectDirectoryURL(for: projectId)
    }

    /// Search projects by text with advanced options
    /// - Parameters:
    ///   - searchText: Search query
    ///   - searchFields: Which fields to search (default: name and tags)
    ///   - matchAllTerms: If true, all terms must match; if false, any term can match (default: false)
    ///   - sort: Sort order for results
    /// - Returns: Array of matching project summaries
    public func searchProjects(
        searchText: String,
        searchFields: SearchFields = [.name, .tags],
        matchAllTerms: Bool = false,
        sort: SortOption = .updatedAtDescending
    ) async throws -> [ProjectSummary] {
        let projects = try await store.listProjects()

        guard !searchText.isEmpty else {
            return sortProjects(projects: projects, sort: sort)
        }

        // Split search text into terms
        let terms = searchText.split(separator: " ").map { String($0).lowercased() }

        let filtered = projects.filter { project in
            let matches: [Bool] = terms.map { term in
                var matched = false

                if searchFields.contains(.name) && project.name.lowercased().contains(term) {
                    matched = true
                }

                if searchFields.contains(.tags) && project.tags.contains(where: { $0.lowercased().contains(term) }) {
                    matched = true
                }

                return matched
            }

            return matchAllTerms ? matches.allSatisfy { $0 } : matches.contains { $0 }
        }

        return sortProjects(projects: filtered, sort: sort)
    }


    /// Rename a project
    /// - Parameters:
    ///   - projectId: Project ID
    ///   - newName: New name
    public func renameProject(projectId: ProjectId, to newName: String) async throws {
        try await store.renameProject(projectId: projectId, to: newName)
    }

    /// Set tags for a project
    /// - Parameters:
    ///   - projectId: Project ID
    ///   - tags: New tags (replaces existing tags)
    public func setTags(projectId: ProjectId, tags: [String]) async throws {
        try await store.setTags(projectId: projectId, tags: tags)
    }

    /// Add a tag to a project
    /// - Parameters:
    ///   - projectId: Project ID
    ///   - tag: Tag to add
    public func addTag(projectId: ProjectId, tag: String) async throws {
        let project = try await store.loadProject(projectId: projectId)
        var tags = project.tags
        if !tags.contains(tag) {
            tags.append(tag)
            try await store.setTags(projectId: projectId, tags: tags)
        }
    }

    /// Remove a tag from a project
    /// - Parameters:
    ///   - projectId: Project ID
    ///   - tag: Tag to remove
    public func removeTag(projectId: ProjectId, tag: String) async throws {
        let project = try await store.loadProject(projectId: projectId)
        let tags = project.tags.filter { $0 != tag }
        try await store.setTags(projectId: projectId, tags: tags)
    }

    /// Duplicate a project (deep copy of all files)
    /// - Parameter projectId: Source project ID
    /// - Returns: New project ID of the duplicate
    public func duplicateProject(projectId: ProjectId) async throws -> ProjectId {
        try await store.duplicateProject(projectId: projectId)
    }

    /// Merge two projects into a new one (second appended after first).
    /// Originals are untouched.
    /// - Returns: The merged project's id.
    public func mergeProjects(_ firstId: ProjectId, _ secondId: ProjectId, name: String? = nil) async throws -> ProjectId {
        try await store.mergeProjects(firstId, secondId, name: name)
    }

    /// Export a project as a portable folder bundle. Returns the bundle URL.
    public func exportProjectBundle(projectId: ProjectId, to destinationFolder: URL) async throws -> URL {
        try await store.exportProjectBundle(projectId: projectId, to: destinationFolder)
    }

    /// Import a project bundle as a new project. Returns the new project id.
    public func importProjectBundle(from bundleURL: URL) async throws -> ProjectId {
        try await store.importProjectBundle(from: bundleURL)
    }

    /// Import any Cameraman bundle (mobile or desktop) with everything the user should be told.
    public func importBundle(from bundleURL: URL) async throws -> BundleImportResult {
        try await store.importBundle(from: bundleURL)
    }

    /// Delete a project: it goes to the Trash
    /// - Parameter projectId: Project ID to delete
    public func deleteProject(projectId: ProjectId) async throws {
        try await store.trashProject(projectId: projectId)
    }

    /// Copy an external file into a project's `assets/` folder, returning the
    /// project-relative path ("assets/<name>"). Shared by drag-drop import and
    /// the MCP server. Pure filesystem work, hence `nonisolated static`; callers
    /// in a sandbox are responsible for security-scoped access on `sourceURL`.
    public nonisolated static func stageAsset(from sourceURL: URL, intoProjectDirectory projectDir: URL, keepExisting: Bool = false) throws -> String {
        let fm = FileManager.default
        guard fm.fileExists(atPath: sourceURL.path) else {
            throw EngineKitError.invalidConfiguration("File not found: \(sourceURL.path). Pass an absolute path to an existing file.")
        }
        let assets = projectDir.appendingPathComponent("assets", isDirectory: true)
        try fm.createDirectory(at: assets, withIntermediateDirectories: true)
        var name = sourceURL.lastPathComponent
        // `keepExisting`: a different file with the same name must not overwrite one already in use.
        if keepExisting, fm.fileExists(atPath: assets.appendingPathComponent(name).path),
           !fm.contentsEqual(atPath: assets.appendingPathComponent(name).path, andPath: sourceURL.path) {
            let base = (name as NSString).deletingPathExtension
            let ext = (name as NSString).pathExtension
            name = "\(base)-\(UUID().uuidString.prefix(6))" + (ext.isEmpty ? "" : ".\(ext)")
        }
        let dest = assets.appendingPathComponent(name)
        if dest.path != sourceURL.path {
            if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
            try fm.copyItem(at: sourceURL, to: dest)
        }
        return "assets/\(name)"
    }

    /// Create a blank project (no recording) for import-based editing.
    public func createEmptyProject(name: String? = nil, tags: [String]? = nil) async throws -> ProjectId {
        try await store.createEmptyProject(name: name, tags: tags)
    }

    public func createProject(from recordingResult: Recorder.RecordingResult, name: String? = nil, tags: [String]? = nil) async throws -> ProjectId {
        try await store.createProject(from: recordingResult, name: name, tags: tags)
    }

    /// Add a new take to an existing project
    /// - Parameters:
    ///   - projectId: Project to add take to
    ///   - recordingResult: Result from recording session
    /// - Returns: The added Take
    public func addTake(projectId: ProjectId, recordingResult: Recorder.RecordingResult) async throws -> Project.Take {
        try await store.addTake(projectId: projectId, recordingResult: recordingResult)
    }

    /// Get a project by ID
    /// - Parameter projectId: Project ID
    /// - Returns: The project
    public func getProject(projectId: ProjectId) async throws -> Project {
        return try await store.loadProject(projectId: projectId)
    }

    /// Update a project
    /// - Parameter project: Project to update
    public func updateProject(_ project: Project) async throws {
        try await store.saveProject(project)
    }

    /// Returns how many project thumbnails were written.
    public func generateMissingThumbnails() async -> Int {
        await store.generateMissingThumbnails()
    }

    /// Get the ExportEngine for exporting projects
    /// - Returns: ExportEngine instance
    public func getExportEngine() async throws -> ExportEngine {
        return ExportEngine(jobQueue: jobQueue, projectStore: store)
    }

    /// Create an AIService instance for the project library
    /// - Returns: Configured AIService
    public func getAIService() async throws -> AIService {
        // Same directory the store uses, so results land where the store (and the MCP reader) look.
        let service = AIService(jobQueue: jobQueue, projectStore: store, projectDirectoryOverride: store.baseDirectory)
        return service
    }

    /// Get the TranscriptionEngine for speech-to-text transcription
    /// - Returns: TranscriptionEngine wired to the shared store and job queue
    public func getTranscriptionEngine() async throws -> TranscriptionEngine {
        return TranscriptionEngine(jobQueue: jobQueue, projectStore: store)
    }

    /// Get the shared job queue for operations
    /// - Returns: JobQueue instance
    public func getJobQueue() async throws -> JobQueue {
        return jobQueue
    }
}
