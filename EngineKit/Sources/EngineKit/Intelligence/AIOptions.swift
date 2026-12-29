//
//  AIOptions.swift
//  EngineKit
//
//  Option structs for the local AI operations.
//

import Foundation

/// Silence detection options
public struct SilenceDetectionOptions: Codable, Equatable {
    /// Silence threshold in dB (lower = more sensitive)
    public let silenceThreshold: Float
    /// Minimum silence duration to detect (seconds)
    public let minSilenceDuration: TimeInterval
    /// Whether to create cut suggestions automatically
    public let autoCreateCuts: Bool

    public init(
        silenceThreshold: Float = -40.0,
        minSilenceDuration: TimeInterval = 1.0,
        autoCreateCuts: Bool = true
    ) {
        self.silenceThreshold = silenceThreshold
        self.minSilenceDuration = minSilenceDuration
        self.autoCreateCuts = autoCreateCuts
    }

    public static let `default` = SilenceDetectionOptions()

    public static let sensitive = SilenceDetectionOptions(
        silenceThreshold: -50.0,
        minSilenceDuration: 0.5
    )

    public static let aggressive = SilenceDetectionOptions(
        silenceThreshold: -30.0,
        minSilenceDuration: 2.0
    )
}

/// Chapter suggestion options
public struct ChapterSuggestionOptions: Codable, Equatable {
    /// Minimum chapter duration (seconds)
    public let minChapterDuration: TimeInterval
    /// Maximum number of chapters to suggest
    public let maxChapters: Int
    /// Whether to use NLP for topic detection
    public let useTopicDetection: Bool

    public init(
        minChapterDuration: TimeInterval = 30.0,
        maxChapters: Int = 20,
        useTopicDetection: Bool = false
    ) {
        self.minChapterDuration = minChapterDuration
        self.maxChapters = maxChapters
        self.useTopicDetection = useTopicDetection
    }

    public static let `default` = ChapterSuggestionOptions()

    public static let shortChapters = ChapterSuggestionOptions(
        minChapterDuration: 15.0,
        maxChapters: 40
    )

    public static let longChapters = ChapterSuggestionOptions(
        minChapterDuration: 60.0,
        maxChapters: 10
    )
}

/// Background generation options
public struct BackgroundGenerationOptions: Codable, Equatable {
    /// Width in pixels
    public let width: Int
    /// Height in pixels
    public let height: Int
    /// Style preset
    public let style: BackgroundStyle

    public init(
        width: Int = 1920,
        height: Int = 1080,
        style: BackgroundStyle = .gradient
    ) {
        self.width = width
        self.height = height
        self.style = style
    }

    public static let `default` = BackgroundGenerationOptions()

    public static let fourK = BackgroundGenerationOptions(
        width: 3840,
        height: 2160
    )

    public static let vertical = BackgroundGenerationOptions(
        width: 1080,
        height: 1920
    )
}

/// Background style
public enum BackgroundStyle: String, Codable {
    case gradient
    case solid
    case pattern
    case abstract
    case minimal
    case professional
    case creative
}

/// Style transfer options
public struct StyleTransferOptions: Codable, Equatable {
    /// Style strength (0.0 - 1.0)
    public let strength: Double
    /// Whether to preserve original colors
    public let preserveColors: Bool
    /// Quality preset
    public let quality: Quality

    public enum Quality: String, Codable {
        case draft
        case normal
        case high
    }

    public init(
        strength: Double = 0.7,
        preserveColors: Bool = true,
        quality: Quality = .normal
    ) {
        self.strength = strength
        self.preserveColors = preserveColors
        self.quality = quality
    }

    public static let `default` = StyleTransferOptions()

    public static let subtle = StyleTransferOptions(strength: 0.3)

    public static let strong = StyleTransferOptions(strength: 0.95)

    public static let highQuality = StyleTransferOptions(quality: .high)
}

/// Background replacement options
public struct BackgroundReplacementOptions: Codable, Equatable {
    /// Edge smoothness (0.0 - 1.0)
    public let edgeSmoothness: Double
    /// Whether to apply lighting adjustment
    public let adjustLighting: Bool
    /// Quality preset
    public let quality: Quality

    public enum Quality: String, Codable {
        case draft
        case normal
        case high
    }

    public init(
        edgeSmoothness: Double = 0.5,
        adjustLighting: Bool = true,
        quality: Quality = .normal
    ) {
        self.edgeSmoothness = edgeSmoothness
        self.adjustLighting = adjustLighting
        self.quality = quality
    }

    public static let `default` = BackgroundReplacementOptions()

    public static let highQuality = BackgroundReplacementOptions(quality: .high)

    public static let smooth = BackgroundReplacementOptions(edgeSmoothness: 0.8)
}
