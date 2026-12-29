//
//  ProjectFilter.swift
//  EngineKit
//

import Foundation

/// Filter for listing projects
public struct ProjectFilter {
    /// Search text (searches in name and tags)
    public var searchText: String
    /// Tags to filter by
    public var tags: [String]
    /// How to match multiple tags (default: all must be present)
    public var tagMatchMode: TagMatchMode
    /// Tags to exclude (projects with these tags will be filtered out)
    public var excludedTags: [String]
    /// Date range filter (based on updatedAt)
    public var dateRange: DateRange?
    /// Duration range filter
    public var durationRange: DurationRange?

    public init(
        searchText: String = "",
        tags: [String] = [],
        tagMatchMode: TagMatchMode = .all,
        excludedTags: [String] = [],
        dateRange: DateRange? = nil,
        durationRange: DurationRange? = nil
    ) {
        self.searchText = searchText
        self.tags = tags
        self.tagMatchMode = tagMatchMode
        self.excludedTags = excludedTags
        self.dateRange = dateRange
        self.durationRange = durationRange
    }

    /// Tag matching mode
    public enum TagMatchMode {
        /// All specified tags must be present
        case all
        /// At least one of the specified tags must be present
        case any
    }

    /// Date range filter
    public struct DateRange {
        public let startDate: Date?
        public let endDate: Date?

        public init(startDate: Date? = nil, endDate: Date? = nil) {
            self.startDate = startDate
            self.endDate = endDate
        }
    }

    /// Duration range filter (in seconds)
    public struct DurationRange {
        public let minDuration: TimeInterval
        public let maxDuration: TimeInterval

        public init(minDuration: TimeInterval = 0, maxDuration: TimeInterval = .infinity) {
            self.minDuration = minDuration
            self.maxDuration = maxDuration
        }
    }
}

/// Sort options for project listings
public enum SortOption {
    case nameAscending
    case nameDescending
    case createdAtAscending
    case createdAtDescending
    case updatedAtAscending
    case updatedAtDescending
    case durationAscending
    case durationDescending
    case tagsAscending
    case tagsDescending
}

/// Search fields for text search
public struct SearchFields: OptionSet {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    /// Search in project name
    public static let name = SearchFields(rawValue: 1 << 0)
    /// Search in project tags
    public static let tags = SearchFields(rawValue: 1 << 1)
}
