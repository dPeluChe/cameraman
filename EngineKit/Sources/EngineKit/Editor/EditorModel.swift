//
//  EditorModel.swift
//  EngineKit
//
//  Created by Ralphy on 2026-01-19.
//

import Foundation

/// Non-destructive editing model for multi-track timeline.
/// All operations modify tracks and clips without affecting source media.
public actor EditorModel {
    /// The project being edited
    var project: Project

    /// Initialize with a project
    /// - Parameter project: The project to edit
    public init(project: Project) {
        self.project = project
        self.project.timeline.ensurePrimaryTrack()
    }

    /// Get the current project state
    public func getProject() -> Project {
        return project
    }

    /// Update the project (for loading a different project)
    public func setProject(_ project: Project) {
        self.project = project
        self.project.timeline.ensurePrimaryTrack()
    }

    // MARK: - Track Operations

    /// Add a new track to the timeline
    public func addTrack(type: Project.TrackType, name: String = "") async -> EditorResult {
        let trackId = project.timeline.addTrack(type: type, name: name)
        project.updatedAt = Date()
        return .successWithInfo(project, .trackAdded(trackId: trackId))
    }

    /// Import a video file as a clip on its own new `.video` track (one row per
    /// import). Single operation so callers get one undo step.
    public func importVideoClip(
        path: String,
        duration: TimeInterval,
        at timelineIn: TimeInterval,
        trackName: String = "",
        position: Project.MediaPosition? = nil,
        belowCamera: Bool = false,
        onTrack existingTrack: UUID? = nil
    ) async -> EditorResult {
        let clip = Project.TimelineClip(
            timelineIn: timelineIn,
            content: .video(Project.VideoClipRef(path: path, sourceOut: duration)),
            position: position
        )
        if let error = EditorValidation.validateClip(clip) {
            return .failure(error)
        }
        let trackId = existingTrack ?? project.timeline.addTrack(type: .video, name: trackName)
        if belowCamera, existingTrack == nil { _ = setTrackBelowCamera(trackId: trackId, belowCamera: true) }
        return await addClip(clip, toTrackId: trackId)
    }

    /// An unlocked track of this type and name with nothing in the span, so related clips share a row.
    public func freeTrack(_ type: Project.TrackType, named name: String, from start: TimeInterval, to end: TimeInterval) -> UUID? {
        project.timeline.tracks.first { track in
            track.type == type && track.name == name && !track.isLocked && track.isFree(from: start, to: end)
        }?.id
    }

    /// Re-point a clip at new media of a new length, unless that runs into its neighbor.
    public func replaceClipContent(clipId: String, inTrackId trackId: UUID, content: Project.ClipContent) async -> EditorResult {
        guard let track = project.timeline.tracks.first(where: { $0.id == trackId }) else {
            return .failure(.trackNotFound(trackId.uuidString))
        }
        guard var clip = track.clips.first(where: { $0.id == clipId }) else {
            return .failure(.clipNotFound(clipId: clipId, trackId: trackId.uuidString))
        }
        clip.content = content
        guard track.isFree(from: clip.timelineIn, to: clip.timelineOut, ignoring: clipId) else {
            return .failure(.invalidClipContent(reason: "It would run into the next clip on its track"))
        }
        return await updateClip(clipId: clipId, inTrackId: trackId, content: content)
    }

    /// Import an audio file as a clip on a new `.audio` track. Used for
    /// voiceover recordings and imported audio. Single operation = one undo step.
    public func importAudioClip(
        path: String,
        duration: TimeInterval,
        at timelineIn: TimeInterval,
        trackName: String = "Voiceover"
    ) async -> EditorResult {
        await addAudioClip(path: path, duration: duration, at: timelineIn, trackName: trackName)
    }

    // MARK: - Clip Operations (universal, works on any track)

    /// Add a clip to a specific track
    public func addClip(
        _ clip: Project.TimelineClip,
        toTrackId trackId: UUID
    ) async -> EditorResult {
        guard let trackIndex = project.timeline.tracks.firstIndex(where: { $0.id == trackId }) else {
            return .failure(.trackNotFound(trackId.uuidString))
        }

        let track = project.timeline.tracks[trackIndex]
        if track.isLocked {
            return .failure(.trackLocked(trackId.uuidString))
        }

        if let error = EditorValidation.validateClip(clip) {
            return .failure(error)
        }
        if let error = validateClipForTrack(clip: clip, track: track) {
            return .failure(error)
        }

        project.timeline.tracks[trackIndex].clips.append(clip)
        project.timeline.tracks[trackIndex].clips.sort { $0.timelineIn < $1.timelineIn }

        recalculateTimelineDuration()
        project.updatedAt = Date()

        return .successWithInfo(project, .clipAdded(clipId: clip.id, trackId: trackId))
    }

    /// Remove a clip from a specific track
    public func removeClip(clipId: String, fromTrackId trackId: UUID) async -> EditorResult {
        guard let trackIndex = project.timeline.tracks.firstIndex(where: { $0.id == trackId }) else {
            return .failure(.trackNotFound(trackId.uuidString))
        }

        let track = project.timeline.tracks[trackIndex]
        if track.isLocked {
            return .failure(.trackLocked(trackId.uuidString))
        }

        guard project.timeline.tracks[trackIndex].clips.contains(where: { $0.id == clipId }) else {
            return .failure(.clipNotFound(clipId: clipId, trackId: trackId.uuidString))
        }

        project.timeline.tracks[trackIndex].clips.removeAll { $0.id == clipId }

        // A non-primary track with no clips left is a ghost: invisible in the
        // UI but still in the array, where it corrupts neighbor-based actions
        // (e.g. "place after track above" reading its end as 0).
        if project.timeline.tracks[trackIndex].clips.isEmpty,
           project.timeline.tracks[trackIndex].type != .primary {
            project.timeline.tracks.remove(at: trackIndex)
        }

        recalculateTimelineDuration()
        project.updatedAt = Date()

        return .successWithInfo(project, .clipRemoved(clipId: clipId, trackId: trackId))
    }

    /// Update a clip's properties
    public func updateClip(
        clipId: String,
        inTrackId trackId: UUID,
        timelineIn: TimeInterval? = nil,
        speed: Double? = nil,
        volume: Double? = nil,
        opacity: Double? = nil,
        position: Project.MediaPosition? = nil,
        content: Project.ClipContent? = nil
    ) async -> EditorResult {
        guard let trackIndex = project.timeline.tracks.firstIndex(where: { $0.id == trackId }) else {
            return .failure(.trackNotFound(trackId.uuidString))
        }
        guard let clipIndex = project.timeline.tracks[trackIndex].clips.firstIndex(where: { $0.id == clipId }) else {
            return .failure(.clipNotFound(clipId: clipId, trackId: trackId.uuidString))
        }
        if project.timeline.tracks[trackIndex].isLocked {
            return .failure(.trackLocked(trackId.uuidString))
        }

        var candidate = project.timeline.tracks[trackIndex].clips[clipIndex]
        if let t = timelineIn { candidate.timelineIn = t }
        if let s = speed { candidate.speed = s }
        if let v = volume { candidate.volume = v }
        if let o = opacity { candidate.opacity = o }
        if let p = position { candidate.position = p }
        if let c = content { candidate.content = c }
        if let error = EditorValidation.validateClip(candidate) {
            return .failure(error)
        }
        if let error = validateClipForTrack(clip: candidate, track: project.timeline.tracks[trackIndex]) {
            return .failure(error)
        }
        project.timeline.tracks[trackIndex].clips[clipIndex] = candidate

        recalculateTimelineDuration()
        project.updatedAt = Date()

        return .success(project)
    }

    /// Move a clip from one track to another
    public func moveClip(
        clipId: String,
        fromTrackId: UUID,
        toTrackId: UUID,
        newTimelineIn: TimeInterval? = nil
    ) async -> EditorResult {
        guard let fromIndex = project.timeline.tracks.firstIndex(where: { $0.id == fromTrackId }) else {
            return .failure(.trackNotFound(fromTrackId.uuidString))
        }
        guard let toIndex = project.timeline.tracks.firstIndex(where: { $0.id == toTrackId }) else {
            return .failure(.trackNotFound(toTrackId.uuidString))
        }
        guard let clipIndex = project.timeline.tracks[fromIndex].clips.firstIndex(where: { $0.id == clipId }) else {
            return .failure(.clipNotFound(clipId: clipId, trackId: fromTrackId.uuidString))
        }
        if project.timeline.tracks[fromIndex].isLocked {
            return .failure(.trackLocked(fromTrackId.uuidString))
        }
        if project.timeline.tracks[toIndex].isLocked {
            return .failure(.trackLocked(toTrackId.uuidString))
        }

        var clip = project.timeline.tracks[fromIndex].clips[clipIndex]

        if let newTime = newTimelineIn {
            clip.timelineIn = newTime
        }
        if let error = EditorValidation.validateClip(clip) {
            return .failure(error)
        }
        if let error = validateClipForTrack(clip: clip, track: project.timeline.tracks[toIndex]) {
            return .failure(error)
        }

        project.timeline.tracks[fromIndex].clips.remove(at: clipIndex)
        project.timeline.tracks[toIndex].clips.append(clip)
        project.timeline.tracks[toIndex].clips.sort { $0.timelineIn < $1.timelineIn }

        recalculateTimelineDuration()
        project.updatedAt = Date()

        return .successWithInfo(project, .clipMoved(clipId: clipId, fromTrackId: fromTrackId, toTrackId: toTrackId))
    }

    /// Split a clip at a given timeline time (works for any clip type in any track)
    public func splitClip(
        clipId: String,
        inTrackId trackId: UUID,
        at timelineTime: TimeInterval
    ) async -> EditorResult {
        guard let trackIndex = project.timeline.tracks.firstIndex(where: { $0.id == trackId }) else {
            return .failure(.trackNotFound(trackId.uuidString))
        }
        guard let clipIndex = project.timeline.tracks[trackIndex].clips.firstIndex(where: { $0.id == clipId }) else {
            return .failure(.clipNotFound(clipId: clipId, trackId: trackId.uuidString))
        }
        if project.timeline.tracks[trackIndex].isLocked {
            return .failure(.trackLocked(trackId.uuidString))
        }

        let clip = project.timeline.tracks[trackIndex].clips[clipIndex]

        guard timelineTime > clip.timelineIn && timelineTime < clip.timelineOut else {
            return .failure(.invalidSplitTime(
                segmentId: clipId,
                timelineIn: clip.timelineIn,
                timelineOut: clip.timelineOut,
                requestedTime: timelineTime
            ))
        }

        let offset = timelineTime - clip.timelineIn
        let (firstContent, secondContent) = splitContent(clip.content, at: offset, speed: clip.speed)

        // Each half gets the part of the parent's effects that falls inside it. Windows are
        // clip-relative, so the second half's are shifted and the halves do not share ids.
        let duration = clip.duration
        let firstClip = Project.TimelineClip(
            timelineIn: clip.timelineIn, content: firstContent,
            speed: clip.speed, volume: clip.volume, opacity: clip.opacity,
            position: clip.position,
            adjustments: Project.Adjustment.slicing(clip.adjustments, clipDuration: duration, from: 0, to: offset, keepIDs: true)
        )
        let secondClip = Project.TimelineClip(
            timelineIn: timelineTime, content: secondContent,
            speed: clip.speed, volume: clip.volume, opacity: clip.opacity,
            position: clip.position,
            adjustments: Project.Adjustment.slicing(clip.adjustments, clipDuration: duration, from: offset, to: duration, keepIDs: false)
        )

        replaceClipInProject(trackIndex: trackIndex, clipIndex: clipIndex, with: [firstClip, secondClip])
        recalculateTimelineDuration()
        project.updatedAt = Date()

        return .successWithInfo(project, .splitCreated(newSegmentId: secondClip.id))
    }
}
