//
//  EditorModel+SegmentOps.swift
//  EngineKit
//
//  Backward-compatible segment operations on the primary track.
//  Overlay and media item operations.
//

import Foundation

extension EditorModel {

    // MARK: - Segment Operations (backward compatible, delegates to primary track)

    /// Trim the beginning of a segment (adjust sourceIn)
    public func trimIn(segmentId: String, newSourceIn: TimeInterval) async -> EditorResult {
        return await trimSegment(segmentId: segmentId, atStart: true) { ref in
            guard newSourceIn >= 0 && newSourceIn < ref.sourceOut else {
                return .failure(.invalidTrimTime(sourceIn: newSourceIn, sourceOut: ref.sourceOut, reason: "newSourceIn must be >= 0 and < sourceOut"))
            }
            ref.sourceIn = newSourceIn
            return nil
        }
    }

    /// Trim the end of a segment (adjust sourceOut)
    public func trimOut(segmentId: String, newSourceOut: TimeInterval) async -> EditorResult {
        return await trimSegment(segmentId: segmentId) { ref in
            guard newSourceOut > ref.sourceIn else {
                return .failure(.invalidTrimTime(sourceIn: ref.sourceIn, sourceOut: newSourceOut, reason: "newSourceOut must be > sourceIn"))
            }
            ref.sourceOut = newSourceOut
            return nil
        }
    }

    /// Shared trim logic: validates primary track, finds clip, applies mutation, adjusts timeline.
    private func trimSegment(
        segmentId: String,
        atStart: Bool = false,
        mutation: (inout Project.RecordingClipRef) -> EditorResult?
    ) async -> EditorResult {
        guard let trackIndex = primaryTrackIndex else {
            return .failure(.trackNotFound("primary"))
        }
        if projectRef.timeline.tracks[trackIndex].isLocked {
            return .failure(.trackLocked("primary"))
        }
        guard let clipIndex = projectRef.timeline.tracks[trackIndex].clips.firstIndex(where: { $0.id == segmentId }) else {
            return .failure(.segmentNotFound(segmentId))
        }

        var clip = projectRef.timeline.tracks[trackIndex].clips[clipIndex]
        guard case .recording(var ref) = clip.content else {
            return .failure(.invalidClipContent(reason: "trim only applies to recording clips"))
        }

        let oldDuration = (ref.sourceOut - ref.sourceIn) / clip.speed
        if let error = mutation(&ref) { return error }
        clip.content = .recording(ref)
        if let error = EditorValidation.validateClip(clip) {
            return .failure(error)
        }
        let newDuration = (ref.sourceOut - ref.sourceIn) / clip.speed

        updateClipInProject(trackIndex: trackIndex, clipIndex: clipIndex, clip: clip)
        // Trim is a ripple: shrinking removes the span of the trimmed end on every track, growing opens it.
        let clipIn = clip.timelineIn
        if atStart {
            rippleStart(of: clip, in: trackIndex, from: oldDuration, to: newDuration)
        } else if newDuration < oldDuration {
            _ = await deleteRange(from: clipIn + newDuration, to: clipIn + oldDuration)
        } else if newDuration > oldDuration {
            insertGap(at: clipIn + oldDuration, width: newDuration - oldDuration)
        }
        recalculateTimelineDuration()

        return .success(projectRef)
    }

    /// The clip keeps its place and its new start plays there, so everything else moves around that point.
    private func rippleStart(of clip: Project.TimelineClip, in primaryIndex: Int, from oldDuration: TimeInterval, to newDuration: TimeInterval) {
        let start = clip.timelineIn, change = newDuration - oldDuration
        for index in projectRef.timeline.tracks.indices
        where index != primaryIndex && !projectRef.timeline.tracks[index].isLocked {
            if change < 0 {
                _ = deleteRangeInTrack(trackIndex: index, startTime: start, endTime: start - change)
            } else {
                shiftClipsAfter(start, by: change, trackIndex: index)
            }
        }
        shiftClipsAfter(start + oldDuration - 0.001, by: change, trackIndex: primaryIndex)
        if change < 0 {
            rippleTimedItems(removing: start, to: start - change)
        } else {
            projectRef.rippleTimedItems(insertingAt: start, width: change)
        }
    }

    /// Split a segment into two parts at a specified timeline time. Goes through `splitClip`, so the
    /// clip's opacity, position and effects are kept and the effects are sliced onto each half.
    public func split(segmentId: String, at timelineTime: TimeInterval) async -> EditorResult {
        guard let trackIndex = primaryTrackIndex else {
            return .failure(.trackNotFound("primary"))
        }
        let track = projectRef.timeline.tracks[trackIndex]
        guard let clip = track.clips.first(where: { $0.id == segmentId }) else {
            return .failure(.segmentNotFound(segmentId))
        }
        guard case .recording = clip.content else {
            return .failure(.invalidClipContent(reason: "split only applies to recording clips"))
        }
        return await splitClip(clipId: segmentId, inTrackId: track.id, at: timelineTime)
    }

    /// Add a new segment to the timeline (recording clip to primary track)
    public func addSegment(
        takeId: UUID,
        sourceIn: TimeInterval,
        sourceOut: TimeInterval,
        timelineIn: TimeInterval
    ) async -> EditorResult {
        if let trackIndex = primaryTrackIndex,
           projectRef.timeline.tracks[trackIndex].isLocked {
            return .failure(.trackLocked("primary"))
        }
        guard projectRef.takes.contains(where: { $0.id == takeId }) else {
            return .failure(.takeNotFound(takeId.uuidString))
        }

        let newClip = Project.TimelineClip(
            timelineIn: timelineIn,
            content: .recording(Project.RecordingClipRef(
                takeId: takeId,
                sourceIn: sourceIn,
                sourceOut: sourceOut
            ))
        )
        if let error = EditorValidation.validateClip(newClip) {
            return .failure(error)
        }

        ensurePrimaryTrack()
        guard let trackIndex = primaryTrackIndex else { return .failure(.trackNotFound("primary")) }
        appendAndSortClip(newClip, trackIndex: trackIndex)
        recalculateTimelineDuration()

        return .successWithInfo(projectRef, .segmentAdded(segmentId: newClip.id))
    }

    /// Delete a segment from the timeline
    public func delete(segmentId: String) async -> EditorResult {
        guard let trackIndex = primaryTrackIndex else {
            return .failure(.trackNotFound("primary"))
        }
        if projectRef.timeline.tracks[trackIndex].isLocked {
            return .failure(.trackLocked("primary"))
        }
        guard let clipIndex = projectRef.timeline.tracks[trackIndex].clips.firstIndex(where: { $0.id == segmentId }) else {
            return .failure(.segmentNotFound(segmentId))
        }

        let clip = projectRef.timeline.tracks[trackIndex].clips[clipIndex]
        let duration = clip.duration

        removeClipFromProject(trackIndex: trackIndex, clipIndex: clipIndex)
        _ = await deleteRange(from: clip.timelineIn, to: clip.timelineIn + duration)

        return .success(projectRef)
    }

    /// Ripple-delete a timeline range across every (unlocked) track: clips inside
    /// the range are removed, clips overlapping it are trimmed/split, and clips
    /// after it shift left so all tracks stay in sync.
    public func deleteRange(from startTime: TimeInterval, to endTime: TimeInterval) async -> EditorResult {
        guard startTime.isFinite, endTime.isFinite, startTime >= 0, startTime < endTime else {
            return .failure(.invalidRange(start: startTime, end: endTime))
        }

        var totalAffected = 0
        for trackIndex in projectRef.timeline.tracks.indices
        where !projectRef.timeline.tracks[trackIndex].isLocked {
            totalAffected += deleteRangeInTrack(trackIndex: trackIndex, startTime: startTime, endTime: endTime)
        }
        rippleTimedItems(removing: startTime, to: endTime)
        recalculateTimelineDuration()

        return .successWithInfo(projectRef, .rangeDeleted(count: totalAffected))
    }

    /// Apply the range deletion to a single track; returns the number of clips
    /// removed or replaced. Pure clip math, so it works for any clip content type.
    private func deleteRangeInTrack(trackIndex: Int, startTime: TimeInterval, endTime: TimeInterval) -> Int {
        var clipsToDelete: [String] = []
        var clipsToReplace: [(id: String, replacements: [Project.TimelineClip])] = []
        let rangeWidth = endTime - startTime

        for clip in projectRef.timeline.tracks[trackIndex].clips {
            let clipEnd = clip.timelineOut

            if clip.timelineIn >= startTime && clipEnd <= endTime {
                clipsToDelete.append(clip.id)
            } else if clip.timelineIn < startTime && clipEnd > endTime {
                let preOffset = startTime - clip.timelineIn
                let postOffset = endTime - clip.timelineIn
                let (preContent, _) = splitContent(clip.content, at: preOffset, speed: clip.speed)
                let (_, postContent) = splitContent(clip.content, at: postOffset, speed: clip.speed)

                clipsToReplace.append((id: clip.id, replacements: [
                    Project.TimelineClip(timelineIn: clip.timelineIn, content: preContent, speed: clip.speed, volume: clip.volume, opacity: clip.opacity, position: clip.position,
                                         adjustments: Project.Adjustment.slicing(clip.adjustments, clipDuration: clip.duration, from: 0, to: preOffset, keepIDs: true)),
                    Project.TimelineClip(timelineIn: endTime, content: postContent, speed: clip.speed, volume: clip.volume, opacity: clip.opacity, position: clip.position,
                                         adjustments: Project.Adjustment.slicing(clip.adjustments, clipDuration: clip.duration, from: postOffset, to: clip.duration, keepIDs: false))
                ]))
            } else if clip.timelineIn < startTime && clipEnd > startTime && clipEnd <= endTime {
                let preOffset = startTime - clip.timelineIn
                let (preContent, _) = splitContent(clip.content, at: preOffset, speed: clip.speed)
                clipsToReplace.append((id: clip.id, replacements: [
                    Project.TimelineClip(timelineIn: clip.timelineIn, content: preContent, speed: clip.speed, volume: clip.volume, opacity: clip.opacity, position: clip.position,
                                         adjustments: Project.Adjustment.slicing(clip.adjustments, clipDuration: clip.duration, from: 0, to: preOffset, keepIDs: true))
                ]))
            } else if clip.timelineIn >= startTime && clip.timelineIn < endTime && clipEnd > endTime {
                let postOffset = endTime - clip.timelineIn
                let (_, postContent) = splitContent(clip.content, at: postOffset, speed: clip.speed)
                clipsToReplace.append((id: clip.id, replacements: [
                    Project.TimelineClip(timelineIn: endTime, content: postContent, speed: clip.speed, volume: clip.volume, opacity: clip.opacity, position: clip.position,
                                         adjustments: Project.Adjustment.slicing(clip.adjustments, clipDuration: clip.duration, from: postOffset, to: clip.duration, keepIDs: true))
                ]))
            }
        }

        applyClipReplacements(clipsToReplace, trackIndex: trackIndex)
        deleteClipsByIds(clipsToDelete, trackIndex: trackIndex)
        shiftClipsAfter(startTime, by: -rangeWidth, trackIndex: trackIndex)
        return clipsToDelete.count + clipsToReplace.count
    }

    // MARK: - Overlay Operations

    /// Update an overlay's transform, style, or timing
    public func addOverlay(projectId: ProjectId, overlay: Project.Overlay) async -> EditorResult {
        if let error = EditorValidation.validateOverlay(overlay, timelineDuration: projectRef.timeline.duration) {
            return .failure(error)
        }
        projectRef.overlays.append(overlay)
        projectRef.updatedAt = Date()
        return .success(projectRef)
    }

    public func updateOverlay(
        projectId: ProjectId,
        overlayId: UUID,
        transform: Project.Overlay.Transform? = nil,
        style: Project.Overlay.Style? = nil,
        start: TimeInterval? = nil,
        end: TimeInterval? = nil,
        animation: Project.Overlay.Animation? = nil
    ) async -> EditorResult {
        guard let index = projectRef.overlays.firstIndex(where: { $0.id == overlayId }) else {
            return .failure(.segmentNotFound(overlayId.uuidString))
        }

        var overlay = projectRef.overlays[index]

        if let newTransform = transform { overlay.transform = newTransform }
        if let newStyle = style { overlay.style = newStyle }
        if let newStart = start { overlay.start = newStart }
        if let newEnd = end { overlay.end = newEnd }
        if let newAnimation = animation { overlay.animation = newAnimation }

        if let error = EditorValidation.validateOverlay(overlay, timelineDuration: projectRef.timeline.duration) {
            return .failure(error)
        }

        updateOverlayInProject(index: index, overlay: overlay)

        return .success(projectRef)
    }

    /// Delete an overlay
    public func deleteOverlay(
        projectId: ProjectId,
        overlayId: UUID
    ) async -> EditorResult {
        guard projectRef.overlays.contains(where: { $0.id == overlayId }) else {
            return .failure(.segmentNotFound(overlayId.uuidString))
        }

        removeOverlayFromProject(overlayId: overlayId)

        return .success(projectRef)
    }

    // MARK: - Media Item Operations (legacy compatibility)

    /// Add an imported media item to the project
    public func addMediaItem(_ item: Project.MediaItem) async -> EditorResult {
        if let error = EditorValidation.validateMediaItem(item) {
            return .failure(error)
        }
        appendMediaItem(item)
        recalculateTimelineDuration()
        return .successWithInfo(projectRef, .mediaItemAdded(mediaItemId: item.id))
    }

    /// Remove a media item from the project
    public func removeMediaItem(id: UUID) async -> EditorResult {
        guard projectRef.mediaItems.contains(where: { $0.id == id }) else {
            return .failure(.mediaItemNotFound(id.uuidString))
        }
        removeMediaItemFromProject(id: id)
        return .success(projectRef)
    }

    /// Update a media item's properties
    public func updateMediaItem(
        id: UUID,
        timelineIn: TimeInterval? = nil,
        duration: TimeInterval? = nil,
        volume: Double? = nil,
        opacity: Double? = nil,
        position: Project.MediaPosition? = nil,
        isMuted: Bool? = nil,
        name: String? = nil
    ) async -> EditorResult {
        guard let index = projectRef.mediaItems.firstIndex(where: { $0.id == id }) else {
            return .failure(.mediaItemNotFound(id.uuidString))
        }

        var candidate = projectRef.mediaItems[index]
        if let timelineIn { candidate.timelineIn = timelineIn }
        if let duration { candidate.duration = duration }
        if let volume { candidate.volume = volume }
        if let opacity { candidate.opacity = opacity }
        if let position { candidate.position = position }
        if let isMuted { candidate.isMuted = isMuted }
        if let name { candidate.name = name }
        if let error = EditorValidation.validateMediaItem(candidate) {
            return .failure(error)
        }
        projectRef.mediaItems[index] = candidate
        projectRef.updatedAt = Date()
        recalculateTimelineDuration()

        return .success(projectRef)
    }
}
