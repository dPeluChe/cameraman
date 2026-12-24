//
//  AppNavigationViewModel.swift
//  App
//
//  Extracted from AppNavigation.swift
//  View model, enums, and notification names for app navigation
//

import Combine
import SwiftUI
import EngineKit

extension Notification.Name {
    static let openProject = Notification.Name("openProject")
}

enum AppNavigationItem: Hashable {
    case home
    case project(ProjectId)
}

enum ProjectLibraryLayout: String, CaseIterable {
    case list
    case grid
}

enum ProjectSortOption: String, CaseIterable {
    case dateUpdated = "Date Updated"
    case name = "Name"
    case duration = "Duration"
    case dateCreated = "Date Created"
}

@MainActor
final class AppNavigationViewModel: ObservableObject {
    @Published private(set) var projects: [ProjectSummary] = []
    @Published var selectedItem: AppNavigationItem = .home
    /// False until a load succeeds, so Home does not greet a returning user as a new one.
    @Published private(set) var hasLoaded = false
    @Published private(set) var loadErrorMessage: String?
    @Published var importNotesMessage: String?
    @Published var libraryLayout: ProjectLibraryLayout = .list
    @Published var searchText: String = ""
    @Published var selectedTagFilter: String? = nil
    @Published var sortOption: ProjectSortOption = .dateUpdated
    @Published var sortDirectionAscending: Bool = false

    private let library: ProjectLibrary
    private var lastLoadTime: Date?
    private var loadsStarted = 0
    private var lastAppliedLoad = 0
    private var thumbnailTask: Task<Void, Never>?
    private let directoryWatcher = ProjectsDirectoryWatcher()

    nonisolated init(library: ProjectLibrary = ProjectLibrary.shared) {
        self.library = library
    }

    /// Live-refresh the library when the Projects directory changes on disk
    /// (e.g. the MCP server creates/deletes a project while this window is open).
    func startWatchingProjectsDirectory() {
        let directory = ProjectStore().baseDirectory
        directoryWatcher.start(directory: directory) { [weak self] in
            Task { await self?.loadProjects(force: true) }
        }
    }

    func stopWatchingProjectsDirectory() {
        directoryWatcher.stop()
    }

    var filteredProjects: [ProjectSummary] {
        var result = projects

        if !searchText.isEmpty {
            let lowercaseSearch = searchText.lowercased()
            result = result.filter { project in
                project.name.lowercased().contains(lowercaseSearch)
            }
        }

        if let tagFilter = selectedTagFilter {
            result = result.filter { project in
                project.tags.contains(tagFilter)
            }
        }

        result.sort { lhs, rhs in
            switch sortOption {
            case .dateUpdated:
                let comparison = lhs.updatedAt.compare(rhs.updatedAt)
                if sortDirectionAscending {
                    return comparison == .orderedAscending
                } else {
                    return comparison == .orderedDescending
                }
            case .dateCreated:
                let comparison = lhs.createdAt.compare(rhs.createdAt)
                if sortDirectionAscending {
                    return comparison == .orderedAscending
                } else {
                    return comparison == .orderedDescending
                }
            case .name:
                let comparison = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
                if sortDirectionAscending {
                    return comparison == .orderedAscending
                } else {
                    return comparison == .orderedDescending
                }
            case .duration:
                if sortDirectionAscending {
                    return lhs.duration < rhs.duration
                } else {
                    return lhs.duration > rhs.duration
                }
            }
        }

        return result
    }

    var recentProjects: [ProjectSummary] {
        Array(projects.sorted { $0.updatedAt > $1.updatedAt }.prefix(6))
    }

    var allTags: [String] {
        var tags = Set<String>()
        for project in projects {
            for tag in project.tags {
                tags.insert(tag)
            }
        }
        return Array(tags).sorted()
    }

    func loadProjects(force: Bool = false) async {
        // Debounce: skip if called within 500ms of last load (force bypasses it,
        // e.g. the filesystem watcher reacting to an external change).
        let now = Date()
        if !force, let last = lastLoadTime, now.timeIntervalSince(last) < 0.5 {
            return
        }
        lastLoadTime = now
        loadsStarted += 1
        let load = loadsStarted

        do {
            let loadedProjects = try await library.listProjects()
            // A slower, older load must not hide a project a newer one already listed.
            guard load > lastAppliedLoad else { return }
            lastAppliedLoad = load
            projects = loadedProjects
            hasLoaded = true
            loadErrorMessage = nil
            fillMissingThumbnails()
        } catch {
            loadErrorMessage = error.localizedDescription
        }
    }

    private func fillMissingThumbnails() {
        guard thumbnailTask == nil, projects.contains(where: { $0.thumbnailPath == nil }) else { return }
        thumbnailTask = Task {
            let written = await library.generateMissingThumbnails()
            thumbnailTask = nil
            if written > 0 { await loadProjects(force: true) }
        }
    }

    func project(for projectId: ProjectId) -> ProjectSummary? {
        projects.first { $0.projectId == projectId }
    }

    func renameProject(projectId: ProjectId, to newName: String) async {
        let trimmedName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            loadErrorMessage = "Project name can't be empty."
            return
        }

        do {
            try await library.renameProject(projectId: projectId, to: trimmedName)
            await loadProjects()
            // If this project is open in the editor, make it reload from disk —
            // otherwise its debounced autosave writes the old name back.
            NotificationCenter.default.post(name: .projectUpdated, object: projectId)
        } catch {
            loadErrorMessage = error.localizedDescription
        }
    }

    func deleteProject(projectId: ProjectId) async {
        do {
            try await library.deleteProject(projectId: projectId)
            if selectedItem == .project(projectId) { selectedItem = .home }
            await loadProjects(force: true)
        } catch {
            loadErrorMessage = error.localizedDescription
        }
    }

    /// Create a blank project (no recording) and open it for import-based editing.
    func createEmptyProject() async {
        do {
            let newId = try await library.createEmptyProject()
            await loadProjects()
            selectedItem = .project(newId)
        } catch {
            loadErrorMessage = error.localizedDescription
        }
    }

    func duplicateProject(projectId: ProjectId) async {
        do {
            let newId = try await library.duplicateProject(projectId: projectId)
            await loadProjects()
            selectedItem = .project(newId)
        } catch {
            loadErrorMessage = error.localizedDescription
        }
    }

    /// Export a project as a portable .cameramanproject folder: the user picks a
    /// destination, then the bundle is revealed in Finder.
    func exportProjectBundle(projectId: ProjectId) async {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Export Here"
        panel.message = "Choose where to save the project bundle"
        guard panel.runModal() == .OK, let destination = panel.url else { return }

        do {
            let bundleURL = try await library.exportProjectBundle(projectId: projectId, to: destination)
            NSWorkspace.shared.activateFileViewerSelecting([bundleURL])
        } catch {
            loadErrorMessage = error.localizedDescription
        }
    }

    /// Import a .cameramanproject bundle (or copied project folder) as a new project.
    func importProjectBundle() async {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.prompt = "Import"
        panel.message = "Choose a .cameramanproject bundle (or a copied project folder)"
        guard panel.runModal() == .OK, let bundleURL = panel.url else { return }

        do {
            let result = try await library.importBundle(from: bundleURL)
            await loadProjects()
            selectedItem = .project(result.projectId)

            var notes: [String] = []
            if !result.mappingNotes.isEmpty {
                notes.append(contentsOf: result.mappingNotes)
            }
            if !result.missingMedia.isEmpty {
                notes.append("Missing media: " + result.missingMedia.joined(separator: ", "))
            }
            if !notes.isEmpty {
                importNotesMessage = notes.joined(separator: "\n")
            }
        } catch {
            loadErrorMessage = error.localizedDescription
        }
    }

    /// Merge two projects into a new one (second appended after first) and select it.
    func mergeProjects(_ firstId: ProjectId, with secondId: ProjectId) async {
        do {
            let newId = try await library.mergeProjects(firstId, secondId)
            await loadProjects()
            selectedItem = .project(newId)
        } catch {
            loadErrorMessage = error.localizedDescription
        }
    }

    func setTags(projectId: ProjectId, tags: [String]) async {
        let cleanedTags = Self.normalizeTags(tags)
        do {
            try await library.setTags(projectId: projectId, tags: cleanedTags)
            await loadProjects()
            NotificationCenter.default.post(name: .projectUpdated, object: projectId)
        } catch {
            loadErrorMessage = error.localizedDescription
        }
    }

    static func parseTagsInput(_ input: String) -> [String] {
        let tokens = input.split(separator: ",")
        return normalizeTags(tokens.map { String($0) })
    }

    private static func normalizeTags(_ tags: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []

        for tag in tags {
            let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            guard !seen.contains(trimmed) else { continue }
            seen.insert(trimmed)
            result.append(trimmed)
        }

        return result
    }

    func clearError() {
        loadErrorMessage = nil
    }

    func clearImportNotes() {
        importNotesMessage = nil
    }

    func toggleLibraryLayout() {
        libraryLayout = libraryLayout == .list ? .grid : .list
    }

    func setTagFilter(_ tag: String?) {
        selectedTagFilter = tag
    }

    func clearFilters() {
        searchText = ""
        selectedTagFilter = nil
    }

    func setSortOption(_ option: ProjectSortOption) {
        sortOption = option
    }

    func toggleSortDirection() {
        sortDirectionAscending.toggle()
    }
}
