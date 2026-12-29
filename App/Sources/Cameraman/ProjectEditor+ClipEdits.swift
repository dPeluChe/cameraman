//
//  ProjectEditor+ClipEdits.swift
//  App
//

import Foundation
import EngineKit

extension ProjectEditor {
    /// Import a video as a clip on its own new video track (one undo step).
    func importVideoClip(path: String, duration: TimeInterval, at timelineIn: TimeInterval, trackName: String = "") async -> EditorResult {
        await performEdit {
            await self.editorModel.importVideoClip(path: path, duration: duration, at: timelineIn, trackName: trackName)
        }
    }

    /// Import an audio file as a clip on its own new audio track (one undo step).
    func importAudioClip(path: String, duration: TimeInterval, at timelineIn: TimeInterval, trackName: String = "Voiceover") async -> EditorResult {
        await performEdit {
            await self.editorModel.importAudioClip(path: path, duration: duration, at: timelineIn, trackName: trackName)
        }
    }

    func addMusic(_ pieces: [RenderedMusic], at start: TimeInterval) async -> EditorResult {
        await performEdit { await self.editorModel.addMusic(pieces, at: start) }
    }

    func replaceMusic(clipId: String, inTrackId trackId: UUID, with music: RenderedMusic) async -> EditorResult {
        await performEdit { await self.editorModel.replaceMusic(clipId: clipId, inTrackId: trackId, with: music) }
    }

    func swapMusicWithPrevious(clipId: String, inTrackId trackId: UUID, in directory: URL) async -> EditorResult {
        await performEdit { await self.editorModel.swapMusicWithPrevious(clipId: clipId, inTrackId: trackId, in: directory) }
    }

    func setTrackDucking(trackId: UUID, level: Double) async -> EditorResult {
        await performEdit { await self.editorModel.setTrackDucking(trackId: trackId, level: level) }
    }

    /// Update a clip on a timeline track — move, trim (via content), reposition.
    func updateClip(
        clipId: String,
        inTrackId trackId: UUID,
        timelineIn: TimeInterval? = nil,
        volume: Double? = nil,
        position: Project.MediaPosition? = nil,
        content: Project.ClipContent? = nil
    ) async -> EditorResult {
        await performEdit {
            await self.editorModel.updateClip(
                clipId: clipId,
                inTrackId: trackId,
                timelineIn: timelineIn,
                volume: volume,
                position: position,
                content: content
            )
        }
    }

    /// Split a clip on a timeline track at a timeline position (one undo step).
    func splitClip(clipId: String, inTrackId trackId: UUID, at timelineTime: TimeInterval) async -> EditorResult {
        await performEdit {
            await self.editorModel.splitClip(clipId: clipId, inTrackId: trackId, at: timelineTime)
        }
    }

    /// Add a per-clip effect (color filter, blur, audio pitch) — one undo step.
    func addAdjustment(_ adjustment: Project.Adjustment, toClipId clipId: String, inTrackId trackId: UUID) async -> EditorResult {
        await performEdit {
            await self.editorModel.addAdjustment(adjustment, toClipId: clipId, inTrackId: trackId)
        }
    }

    /// Update a clip effect's value (e.g. slider drag) by its id.
    func updateAdjustment(_ adjustment: Project.Adjustment, inClipId clipId: String, trackId: UUID) async -> EditorResult {
        await performEdit {
            await self.editorModel.updateAdjustment(adjustment, inClipId: clipId, trackId: trackId)
        }
    }

    /// Remove a clip effect by its id.
    func removeAdjustment(_ id: UUID, fromClipId clipId: String, inTrackId trackId: UUID) async -> EditorResult {
        await performEdit {
            await self.editorModel.removeAdjustment(id, fromClipId: clipId, inTrackId: trackId)
        }
    }

    /// Reorder a video track among its siblings (also changes compositing z-order).
    func moveVideoTrack(trackId: UUID, up: Bool) async -> EditorResult {
        await performEdit {
            await self.editorModel.moveVideoTrack(trackId: trackId, up: up)
        }
    }

    /// Mute/unmute a timeline track (persists in the project, unlike UI-only mutes).
    func setTrackMuted(trackId: UUID, muted: Bool) async -> EditorResult {
        await performEdit {
            await self.editorModel.setTrackMuted(trackId: trackId, muted: muted)
        }
    }

    /// Remove a clip from a timeline track.
    func removeClip(clipId: String, fromTrackId trackId: UUID) async -> EditorResult {
        await performEdit {
            await self.editorModel.removeClip(clipId: clipId, fromTrackId: trackId)
        }
    }
}
