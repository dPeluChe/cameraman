//
//  EditorModel+Tracks.swift
//  EngineKit
//
//  Split out of EditorModel.swift.
//

import Foundation

extension EditorModel {

    /// Swap a .video track with its nearest .video neighbor (up = earlier in the
    /// array). Order matters twice: row order in the timeline UI and compositing
    /// z-order (later tracks render on top).
    public func moveVideoTrack(trackId: UUID, up: Bool) async -> EditorResult {
        let videoIndices = project.timeline.tracks.indices.filter {
            project.timeline.tracks[$0].type == .video
        }
        guard let position = videoIndices.firstIndex(where: {
            project.timeline.tracks[$0].id == trackId
        }) else {
            return .failure(.trackNotFound(trackId.uuidString))
        }
        if project.timeline.tracks[videoIndices[position]].isLocked {
            return .failure(.trackLocked(trackId.uuidString))
        }

        let neighborPosition = up ? position - 1 : position + 1
        guard videoIndices.indices.contains(neighborPosition) else {
            // Already first/last — nothing to do, not an error
            return .successWithInfo(project, .trackMoved(trackId: trackId))
        }

        project.timeline.tracks.swapAt(videoIndices[position], videoIndices[neighborPosition])
        project.updatedAt = Date()
        return .successWithInfo(project, .trackMoved(trackId: trackId))
    }

    /// Remove a track from the timeline by ID
    public func removeTrack(trackId: UUID) async -> EditorResult {
        guard let index = project.timeline.tracks.firstIndex(where: { $0.id == trackId }) else {
            return .failure(.trackNotFound(trackId.uuidString))
        }
        if project.timeline.tracks[index].type == .primary {
            return .failure(.invalidTrackType(expected: "non-primary", got: "primary"))
        }
        if project.timeline.tracks[index].isLocked {
            return .failure(.trackLocked(trackId.uuidString))
        }
        project.timeline.tracks.remove(at: index)
        recalculateTimelineDuration()
        project.updatedAt = Date()
        return .successWithInfo(project, .trackRemoved(trackId: trackId))
    }

    /// Toggle track mute state
    public func setTrackMuted(trackId: UUID, muted: Bool) async -> EditorResult {
        guard let index = project.timeline.tracks.firstIndex(where: { $0.id == trackId }) else {
            return .failure(.trackNotFound(trackId.uuidString))
        }
        project.timeline.tracks[index].isMuted = muted
        project.updatedAt = Date()
        return .success(project)
    }

    /// `level` 1 turns ducking off. Embedded video audio can be the speech itself, so only audio tracks duck.
    public func setTrackDucking(trackId: UUID, level: Double) -> EditorResult {
        guard let index = project.timeline.tracks.firstIndex(where: { $0.id == trackId }) else {
            return .failure(.trackNotFound(trackId.uuidString))
        }
        guard project.timeline.tracks[index].type == .audio else {
            return .failure(.invalidTrackType(expected: "audio", got: project.timeline.tracks[index].type.rawValue))
        }
        if let error = EditorValidation.validateUnitValue(level, field: "ducking") { return .failure(error) }
        project.timeline.tracks[index].duckingLevel = level == 1 ? nil : level
        project.updatedAt = Date()
        return .success(project)
    }

    /// Turn the mic's voice isolation on or off. The clean copy is made by `VoiceIsolation.prepare` first; until it
    /// exists the original mic plays.
    public func setMicVoiceIsolation(_ on: Bool) -> EditorResult {
        guard project.primarySources?.audio?.mic != nil else {
            return .failure(.insufficientMedia)
        }
        project.micVoiceIsolation = on
        project.updatedAt = Date()
        return .success(project)
    }

    /// Draw a video track under or over the camera
    public func setTrackBelowCamera(trackId: UUID, belowCamera: Bool) -> EditorResult {
        guard let index = project.timeline.tracks.firstIndex(where: { $0.id == trackId }) else {
            return .failure(.trackNotFound(trackId.uuidString))
        }
        project.timeline.tracks[index].belowCamera = belowCamera
        project.updatedAt = Date()
        return .success(project)
    }

    /// Toggle track lock state
    public func setTrackLocked(trackId: UUID, locked: Bool) async -> EditorResult {
        guard let index = project.timeline.tracks.firstIndex(where: { $0.id == trackId }) else {
            return .failure(.trackNotFound(trackId.uuidString))
        }
        project.timeline.tracks[index].isLocked = locked
        project.updatedAt = Date()
        return .success(project)
    }

    /// Update track volume
    public func setTrackVolume(trackId: UUID, volume: Double) async -> EditorResult {
        guard let index = project.timeline.tracks.firstIndex(where: { $0.id == trackId }) else {
            return .failure(.trackNotFound(trackId.uuidString))
        }
        if let error = EditorValidation.validateUnitValue(volume, field: "track volume") {
            return .failure(error)
        }
        project.timeline.tracks[index].volume = volume
        project.updatedAt = Date()
        return .success(project)
    }
}
