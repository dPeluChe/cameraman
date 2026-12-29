//
//  EditorModel+Helpers.swift
//  EngineKit
//
//  Split out of EditorModel.swift.
//

import Foundation

extension EditorModel {
    // MARK: - Internal Accessors (for extension files)

    var projectRef: Project {
        get { project }
        set { project = newValue }
    }

    var primaryTrackIndex: Int? {
        project.timeline.primaryTrackIndex
    }

    func ensurePrimaryTrack() {
        project.timeline.ensurePrimaryTrack()
    }

    // MARK: - Internal Mutation Helpers

    func recalculateTimelineDuration() {
        var maxEnd: TimeInterval = 0
        for track in project.timeline.tracks {
            for clip in track.clips {
                maxEnd = max(maxEnd, clip.timelineOut)
            }
        }
        for overlay in project.overlays {
            maxEnd = max(maxEnd, overlay.end)
        }
        for item in project.mediaItems {
            maxEnd = max(maxEnd, item.timelineOut)
        }
        project.timeline.duration = maxEnd
    }

    func updateClipInProject(trackIndex: Int, clipIndex: Int, clip: Project.TimelineClip) {
        project.timeline.tracks[trackIndex].clips[clipIndex] = clip
    }

    func replaceClipInProject(trackIndex: Int, clipIndex: Int, with clips: [Project.TimelineClip]) {
        project.timeline.tracks[trackIndex].clips.remove(at: clipIndex)
        for (offset, clip) in clips.enumerated() {
            project.timeline.tracks[trackIndex].clips.insert(clip, at: clipIndex + offset)
        }
    }

    func removeClipFromProject(trackIndex: Int, clipIndex: Int) {
        project.timeline.tracks[trackIndex].clips.remove(at: clipIndex)
    }

    func appendAndSortClip(_ clip: Project.TimelineClip, trackIndex: Int) {
        project.timeline.tracks[trackIndex].clips.append(clip)
        project.timeline.tracks[trackIndex].clips.sort { $0.timelineIn < $1.timelineIn }
    }

    func applyClipReplacements(_ replacements: [(id: String, replacements: [Project.TimelineClip])], trackIndex: Int) {
        for replacement in replacements {
            if let idx = project.timeline.tracks[trackIndex].clips.firstIndex(where: { $0.id == replacement.id }) {
                replaceClipInProject(trackIndex: trackIndex, clipIndex: idx, with: replacement.replacements)
            }
        }
    }

    func rippleTimedItems(removing start: TimeInterval, to end: TimeInterval) {
        project.rippleTimedItems(removing: start, to: end)
    }

    /// Opens `width` seconds at `time` on every unlocked track and for timed items (trim extension).
    func insertGap(at time: TimeInterval, width: TimeInterval) {
        for t in project.timeline.tracks.indices where !project.timeline.tracks[t].isLocked {
            shiftClipsAfter(time, by: width, trackIndex: t)
        }
        project.rippleTimedItems(insertingAt: time, width: width)
    }

    func deleteClipsByIds(_ ids: [String], trackIndex: Int) {
        let idsToRemove = Set(ids)
        project.timeline.tracks[trackIndex].clips.removeAll { idsToRemove.contains($0.id) }
    }

    func shiftClipsAfter(_ time: TimeInterval, by delta: TimeInterval, trackIndex: Int) {
        for i in 0..<project.timeline.tracks[trackIndex].clips.count {
            if project.timeline.tracks[trackIndex].clips[i].timelineIn >= time {
                project.timeline.tracks[trackIndex].clips[i].timelineIn += delta
            }
        }
    }

    func updateOverlayInProject(index: Int, overlay: Project.Overlay) {
        project.overlays[index] = overlay
        project.updatedAt = Date()
    }

    func removeOverlayFromProject(overlayId: UUID) {
        project.overlays.removeAll { $0.id == overlayId }
        project.updatedAt = Date()
    }

    func appendMediaItem(_ item: Project.MediaItem) {
        project.mediaItems.append(item)
        project.updatedAt = Date()
    }

    func removeMediaItemFromProject(id: UUID) {
        project.mediaItems.removeAll { $0.id == id }
        project.updatedAt = Date()
    }

    func updateMediaItemInProject(
        index: Int,
        timelineIn: TimeInterval?, duration: TimeInterval?,
        volume: Double?, opacity: Double?,
        position: Project.MediaPosition?, isMuted: Bool?, name: String?
    ) {
        if let t = timelineIn { project.mediaItems[index].timelineIn = t }
        if let d = duration { project.mediaItems[index].duration = d }
        if let v = volume { project.mediaItems[index].volume = v }
        if let o = opacity { project.mediaItems[index].opacity = o }
        if let p = position { project.mediaItems[index].position = p }
        if let m = isMuted { project.mediaItems[index].isMuted = m }
        if let n = name { project.mediaItems[index].name = n }
        project.updatedAt = Date()
    }

    // MARK: - Validation

    func validateClipForTrack(clip: Project.TimelineClip, track: Project.TimelineTrack) -> EditorError? {
        switch track.type {
        case .primary:
            if case .audio = clip.content {
                return .invalidClipContent(reason: "Primary track does not accept audio clips")
            }
            return nil
        case .video:
            switch clip.content {
            case .image, .video, .color: return nil
            default: return .invalidClipContent(reason: "Video track only accepts image, video, or color clips")
            }
        case .audio:
            if case .audio = clip.content { return nil }
            return .invalidClipContent(reason: "Audio track only accepts audio clips")
        }
    }

    /// Split clip content at a given offset, returning two new content values
    func splitContent(
        _ content: Project.ClipContent,
        at offset: TimeInterval,
        speed: Double
    ) -> (Project.ClipContent, Project.ClipContent) {
        switch content {
        case .recording(let ref):
            let sourceSplit = ref.sourceIn + (offset * speed)
            return (
                .recording(Project.RecordingClipRef(takeId: ref.takeId, sourceIn: ref.sourceIn, sourceOut: sourceSplit, zoom: ref.zoom, cameraPosition: ref.cameraPosition, audioMuted: ref.audioMuted)),
                .recording(Project.RecordingClipRef(takeId: ref.takeId, sourceIn: sourceSplit, sourceOut: ref.sourceOut, zoom: ref.zoom, cameraPosition: ref.cameraPosition, audioMuted: ref.audioMuted))
            )
        case .video(let ref):
            let sourceSplit = ref.sourceIn + (offset * speed)
            return (.video(Project.VideoClipRef(path: ref.path, sourceIn: ref.sourceIn, sourceOut: sourceSplit)),
                    .video(Project.VideoClipRef(path: ref.path, sourceIn: sourceSplit, sourceOut: ref.sourceOut)))
        case .image(let ref):
            return (.image(Project.ImageClipRef(path: ref.path, duration: offset)),
                    .image(Project.ImageClipRef(path: ref.path, duration: ref.duration - offset)))
        case .audio(let ref):
            let sourceOffset = offset * speed
            return (.audio(Project.AudioClipRef(path: ref.path, duration: sourceOffset, sourceIn: ref.sourceIn)),
                    .audio(Project.AudioClipRef(path: ref.path, duration: ref.duration - sourceOffset, sourceIn: ref.sourceIn + sourceOffset)))
        case .color(let ref):
            return (.color(Project.ColorClipRef(hexColor: ref.hexColor, duration: offset)),
                    .color(Project.ColorClipRef(hexColor: ref.hexColor, duration: ref.duration - offset)))
        }
    }
}
