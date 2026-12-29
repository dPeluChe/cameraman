//
//  AIModels.swift
//  EngineKit
//
//  Created by Ralphy on 2026-01-19.
//

import Foundation

/// AI suggestion for improving a video project
public struct Suggestion: Codable, Identifiable, Equatable {
    /// Unique identifier
    public let id: UUID
    /// Type of suggestion
    public let type: SuggestionType
    /// Human-readable title
    public let title: String
    /// Detailed description
    public let description: String
    /// Confidence score (0.0 - 1.0)
    public let confidence: Double
    /// Start time on timeline (seconds)
    public let timelineIn: TimeInterval
    /// End time on timeline (seconds)
    public let timelineOut: TimeInterval
    /// Additional metadata
    public let metadata: [String: AIAnyCodable]

    public init(
        id: UUID,
        type: SuggestionType,
        title: String,
        description: String,
        confidence: Double,
        timelineIn: TimeInterval,
        timelineOut: TimeInterval,
        metadata: [String: Any] = [:]
    ) {
        self.id = id
        self.type = type
        self.title = title
        self.description = description
        self.confidence = confidence
        self.timelineIn = timelineIn
        self.timelineOut = timelineOut
        self.metadata = metadata.mapValues { AIAnyCodable($0) }
    }

    /// Helper to get metadata value
    public func metadata<T>(_ key: String, as type: T.Type) -> T? {
        metadata[key]?.value as? T
    }

    /// Equatable conformance (metadata comparison is shallow)
    public static func == (lhs: Suggestion, rhs: Suggestion) -> Bool {
        lhs.id == rhs.id &&
        lhs.type == rhs.type &&
        lhs.title == rhs.title &&
        lhs.description == rhs.description &&
        lhs.confidence == rhs.confidence &&
        lhs.timelineIn == rhs.timelineIn &&
        lhs.timelineOut == rhs.timelineOut &&
        lhs.metadata.keys == rhs.metadata.keys
    }

    /// Coding keys to handle AnyCodable metadata
    enum CodingKeys: String, CodingKey {
        case id
        case type
        case title
        case description
        case confidence
        case timelineIn
        case timelineOut
        case metadata
    }
}

/// Type of AI suggestion
public enum SuggestionType: String, Codable {
    /// Remove silent section
    case removeSilence
    /// Create chapter marker
    case createChapter
    /// Suggest cut point
    case suggestCut
    /// Suggest overlay addition
    case suggestOverlay
    /// Suggest zoom application
    case suggestZoom
    /// Suggest background change
    case suggestBackground
}

/// Reference to an AI-generated or external asset
public struct AssetRef: Codable, Equatable {
    /// Unique identifier
    public let id: UUID
    /// Asset type
    public let type: AssetType
    /// Asset filename
    public let filename: String
    /// Asset data (for local storage)
    public let data: Data
    /// URL (if cloud-hosted)
    public let url: URL?
    /// Thumbnail data (optional)
    public let thumbnail: Data?
    /// Metadata
    public let metadata: [String: String]

    public init(
        id: UUID = UUID(),
        type: AssetType,
        filename: String,
        data: Data,
        url: URL? = nil,
        thumbnail: Data? = nil,
        metadata: [String: String] = [:]
    ) {
        self.id = id
        self.type = type
        self.filename = filename
        self.data = data
        self.url = url
        self.thumbnail = thumbnail
        self.metadata = metadata
    }

    /// Create AssetRef from local file
    public static func from(fileAt path: URL, type: AssetType) throws -> AssetRef {
        let data = try Data(contentsOf: path)
        return AssetRef(
            type: type,
            filename: path.lastPathComponent,
            data: data,
            url: nil,
            thumbnail: nil
        )
    }
}

/// Type of asset
public enum AssetType: String, Codable {
    /// Image background
    case image
    /// Video background
    case video
    /// Styled video
    case styledVideo
    /// Processed camera video
    case processedCamera
}

// MARK: - AI Provider Protocol

/// AI provider for cloud-based AI operations
public protocol AIProvider {
    /// Generate a background image
    func generateBackground(
        prompt: String,
        width: Int,
        height: Int,
        style: BackgroundStyle
    ) async throws -> AssetRef

    /// Apply style transfer to video
    func applyStyleTransfer(
        projectId: ProjectId,
        style: String,
        strength: Double
    ) async throws -> AssetRef

    /// Replace background in camera track
    func replaceCameraBackground(
        projectId: ProjectId,
        background: AssetRef,
        edgeSmoothness: Double
    ) async throws -> AssetRef
}

// MARK: - Errors

/// AI service errors
public enum AIServiceError: Error, LocalizedError {
    case noAudioTrack
    case transcriptNotFound
    case noProviderConfigured
    case audioAnalysisFailed(String)
    case providerError(String)
    case invalidAsset
    case generationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .noAudioTrack:
            return "No audio track found in project"
        case .transcriptNotFound:
            return "Transcript not found. Please run transcription first."
        case .noProviderConfigured:
            return "No AI provider configured"
        case .audioAnalysisFailed(let message):
            return "Audio analysis failed: \(message)"
        case .providerError(let message):
            return "Provider error: \(message)"
        case .invalidAsset:
            return "Invalid asset reference"
        case .generationFailed(let message):
            return "Generation failed: \(message)"
        }
    }
}

// MARK: - AIAnyCodable Helper

/// Helper type for encoding/decoding Any values in AI metadata
public struct AIAnyCodable: Codable {
    public let value: Any

    public init(_ value: Any) {
        self.value = value
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()

        if let intValue = try? container.decode(Int.self) {
            value = intValue
        } else if let doubleValue = try? container.decode(Double.self) {
            value = doubleValue
        } else if let stringValue = try? container.decode(String.self) {
            value = stringValue
        } else if let boolValue = try? container.decode(Bool.self) {
            value = boolValue
        } else if let arrayValue = try? container.decode([AIAnyCodable].self) {
            value = arrayValue.map { $0.value }
        } else if let dictValue = try? container.decode([String: AIAnyCodable].self) {
            value = dictValue.mapValues { $0.value }
        } else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "AIAnyCodable value cannot be decoded"
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()

        switch value {
        case let intValue as Int:
            try container.encode(intValue)
        case let doubleValue as Double:
            try container.encode(doubleValue)
        case let stringValue as String:
            try container.encode(stringValue)
        case let boolValue as Bool:
            try container.encode(boolValue)
        case let arrayValue as [Any]:
            try container.encode(arrayValue.map { AIAnyCodable($0) })
        case let dictValue as [String: Any]:
            try container.encode(dictValue.mapValues { AIAnyCodable($0) })
        default:
            throw EncodingError.invalidValue(
                value,
                EncodingError.Context(
                    codingPath: container.codingPath,
                    debugDescription: "AIAnyCodable value cannot be encoded"
                )
            )
        }
    }
}
