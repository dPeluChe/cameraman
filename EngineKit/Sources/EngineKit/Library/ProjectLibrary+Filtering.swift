//
//  ProjectLibrary+Filtering.swift
//  EngineKit
//

import Foundation

extension ProjectLibrary {
    /// Apply filter to project list
    func applyFilter(projects: [ProjectSummary], filter: ProjectFilter) -> [ProjectSummary] {
        var filtered = projects

        // Apply text search
        if !filter.searchText.isEmpty {
            let terms = filter.searchText.split(separator: " ").map { String($0).lowercased() }
            filtered = filtered.filter { project in
                // Check if all terms match (in name or tags)
                return terms.allSatisfy { term in
                    project.name.lowercased().contains(term) ||
                    project.tags.contains { $0.lowercased().contains(term) }
                }
            }
        }

        // Apply tag filtering
        if !filter.tags.isEmpty {
            switch filter.tagMatchMode {
            case .all:
                // All specified tags must be present
                filtered = filtered.filter { project in
                    filter.tags.allSatisfy { project.tags.contains($0) }
                }
            case .any:
                // At least one of the specified tags must be present
                filtered = filtered.filter { project in
                    filter.tags.contains { project.tags.contains($0) }
                }
            }
        }

        // Exclusion stands on its own: a filter that only excludes must still filter.
        if !filter.excludedTags.isEmpty {
            filtered = filtered.filter { project in
                !filter.excludedTags.contains { project.tags.contains($0) }
            }
        }

        // Apply date range filter
        if let dateRange = filter.dateRange {
            filtered = filtered.filter { project in
                if let startDate = dateRange.startDate {
                    if project.updatedAt < startDate {
                        return false
                    }
                }
                if let endDate = dateRange.endDate {
                    if project.updatedAt > endDate {
                        return false
                    }
                }
                return true
            }
        }

        // Apply duration range filter
        if let durationRange = filter.durationRange {
            filtered = filtered.filter { project in
                project.duration >= durationRange.minDuration &&
                project.duration <= durationRange.maxDuration
            }
        }

        return filtered
    }

    /// Sort projects by specified option
    func sortProjects(projects: [ProjectSummary], sort: SortOption) -> [ProjectSummary] {
        switch sort {
        case .nameAscending:
            return projects.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .nameDescending:
            return projects.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedDescending }
        case .createdAtAscending:
            return projects.sorted { $0.createdAt < $1.createdAt }
        case .createdAtDescending:
            return projects.sorted { $0.createdAt > $1.createdAt }
        case .updatedAtAscending:
            return projects.sorted { $0.updatedAt < $1.updatedAt }
        case .updatedAtDescending:
            return projects.sorted { $0.updatedAt > $1.updatedAt }
        case .durationAscending:
            return projects.sorted { $0.duration < $1.duration }
        case .durationDescending:
            return projects.sorted { $0.duration > $1.duration }
        case .tagsAscending:
            return projects.sorted { lhs, rhs in
                let lhsTags = lhs.tags.joined(separator: ", ").lowercased()
                let rhsTags = rhs.tags.joined(separator: ", ").lowercased()
                return lhsTags.localizedCaseInsensitiveCompare(rhsTags) == .orderedAscending
            }
        case .tagsDescending:
            return projects.sorted { lhs, rhs in
                let lhsTags = lhs.tags.joined(separator: ", ").lowercased()
                let rhsTags = rhs.tags.joined(separator: ", ").lowercased()
                return lhsTags.localizedCaseInsensitiveCompare(rhsTags) == .orderedDescending
            }
        }
    }
}
