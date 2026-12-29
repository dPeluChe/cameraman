//
//  CompositionBuilderError.swift
//  EngineKit
//
//  Errors thrown by CompositionBuilder.
//

import Foundation

public enum CompositionBuilderError: Error, Equatable, Sendable {
    case failedToCreateTrack(String)
    case sourceFileNotFound(String)

    public var localizedDescription: String {
        switch self {
        case .failedToCreateTrack(let type):
            return "Failed to create \(type) track in composition"
        case .sourceFileNotFound(let path):
            return "Source file not found: \(path)"
        }
    }
}
