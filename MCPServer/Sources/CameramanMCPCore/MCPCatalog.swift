//
//  MCPCatalog.swift
//  cameraman-mcp
//
//  The `tools/list` catalog: name, description, and JSON-Schema for each tool.
//

import Foundation
import EngineKit

extension MCPTools {

    /// Tool definitions returned by `tools/list`.
    static let catalog: [[String: Any]] =
        projectTools + clipTools + motionTools + musicTools + trackTools + deliveryTools + canvasTools + overlayTools

    // MARK: - Projects / management

    static var projectTools: [[String: Any]] {
        [
            tool("list_projects",
                 "List Project Studio projects with id, name, tags, duration and timestamps. Pass `query` to search by name and tags.",
                 properties: [
                    "query": str("Optional search text (name and tags)"),
                    "matchAllTerms": bool("With query: require every term to match (default false)")
                 ],
                 required: []),

            tool("get_project",
                 "Get the project: timeline tracks & clips (with ids), canvas, takes, overlays and per-clip adjustments, plus subtitleCount. Subtitle cues are omitted unless include has subtitles (they can be large); the transcript text is get_captions. Call this first to discover track/clip ids for editing.",
                 properties: [
                    "projectId": str("Project UUID"),
                    "include": array("Optional extras: \"subtitles\" (omitted by default)")
                 ],
                 required: ["projectId"]),

            tool("create_empty_project",
                 "Create a new empty project (no recording) ready for importing media and editing. Returns the new project id.",
                 properties: [
                    "name": str("Optional project name"),
                    "tags": array("Optional list of tag strings")
                 ],
                 required: []),

            tool("duplicate_project",
                 "Clone a project (timeline, media and all) into a new project. Returns the new project id — handy for safe experiments on a copy.",
                 properties: ["projectId": str("Project UUID to clone")],
                 required: ["projectId"]),

            tool("update_project",
                 "Rename a project, replace its tags, or turn the mic's voice isolation on or off (not for timeline edits). Pass only what changes.",
                 properties: [
                    "projectId": str("Project UUID"),
                    "name": str("New name"),
                    "tags": array("Replacement tag strings (replaces all existing tags)"),
                    "voiceIsolation": bool("Mic track: keep only the voice (background noise, keyboard, room hum removed) in preview and export. Made once on this Mac, about a second per minute")
                 ],
                 required: ["projectId"]),

            tool("delete_project",
                 "Delete a project and all its files. They go to the Mac's Trash, where the person can put them back.",
                 properties: ["projectId": str("Project UUID")],
                 required: ["projectId"]),

            tool("merge_projects",
                 "Merge two projects into a new one (second appended after first). Returns the new project id.",
                 properties: [
                    "firstId": str("First project UUID"),
                    "secondId": str("Second project UUID"),
                    "name": str("Optional name for the merged project")
                 ],
                 required: ["firstId", "secondId"]),

            tool("export_bundle",
                 "Export a portable, editable project package (.cameramanproject) into a folder. Returns the bundle path. For a final video use export_project.",
                 properties: [
                    "projectId": str("Project UUID"),
                    "destinationFolder": str("Absolute path to an existing destination folder")
                 ],
                 required: ["projectId", "destinationFolder"]),

            tool("import_bundle",
                 "Import a .cameramanproject bundle as a new project. Returns the new project id.",
                 properties: ["bundlePath": str("Absolute path to a .cameramanproject bundle")],
                 required: ["bundlePath"]),

            tool("start_recording",
                 "Start a screen recording of the main display. Returns immediately; call stop_recording to finalize it into a project. The host process needs Screen Recording permission (and Microphone, if captureMicAudio is true).",
                 properties: [
                    "captureSystemAudio": bool("Capture system audio (default true)"),
                    "captureMicAudio": bool("Capture microphone (default false)")
                 ],
                 required: []),

            tool("stop_recording",
                 "Stop the in-flight recording and create a project from it. Returns the new project id.",
                 properties: [
                    "name": str("Optional project name"),
                    "tags": array("Optional list of tag strings")
                 ],
                 required: [])
        ]
    }

    // MARK: - Clips & adjustments

    static var clipTools: [[String: Any]] {
        [
            tool("add_clip",
                 "Add a clip as a NEW track (video/image/color on a video track, audio on an audio track) at timeline time `at`. type=image|video|audio need an absolute `path` (copied into the project); color uses hexColor. video/audio need `duration`; image defaults to 5s, color to 3s (hexColor default #000000). Returns the timeline with the new clip id.",
                 properties: [
                    "projectId": str("Project UUID"),
                    "type": strEnum("Clip type", ["image", "video", "audio", "color"]),
                    "at": num("Timeline start time in seconds"),
                    "path": str("Absolute path to an existing media file (image/video/audio)"),
                    "duration": num("Duration in seconds (required for video/audio)"),
                    "sourceIn": num("Start offset inside the source (audio, default 0)"),
                    "hexColor": str("Color card hex like #000000 (color)")
                 ],
                 required: ["projectId", "type", "at"]),

            tool("split_clip",
                 "Cut a clip into two at a timeline time (seconds). Works on any clip type. Both halves get new ids, returned as leftClipId and rightClipId; split one clip at a time.",
                 properties: [
                    "projectId": str("Project UUID"),
                    "trackId": str("Track UUID (from get_project)"),
                    "clipId": str("Clip id (from get_project)"),
                    "atTime": num("Timeline time in seconds, strictly inside the clip")
                 ],
                 required: ["projectId", "trackId", "clipId", "atTime"]),

            tool("delete_clip",
                 "Remove ONE clip from its track, leaving a gap; other clips do not move. To cut a time span across all tracks and close the gap, use delete_range.",
                 properties: [
                    "projectId": str("Project UUID"),
                    "trackId": str("Track UUID"),
                    "clipId": str("Clip id")
                 ],
                 required: ["projectId", "trackId", "clipId"]),

            tool("edit_clip",
                 "Edit a clip in one call: reposition (timelineIn), move to another track (toTrackId), retime (speed/volume/opacity), mute (audioMuted), trim its source window (sourceIn/sourceOut) and/or, on a recording clip, place the camera for that clip only (camera; resetCamera goes back to the layout's). Pass only what changes. To give a stretch of the video its own camera position or size, split_clip the recording at the boundaries and set camera on each part: it keeps the camera's mask, border and background removal; never add camera.mov as a separate video clip for this. For video/recording, sourceIn/sourceOut are source-relative seconds; for audio sourceOut sets duration; for image/color sourceOut sets on-screen duration.",
                 properties: [
                    "projectId": str("Project UUID"),
                    "trackId": str("Current track UUID"),
                    "clipId": str("Clip id"),
                    "timelineIn": num("New timeline start in seconds"),
                    "toTrackId": str("Destination track UUID (to move across tracks)"),
                    "speed": num("Playback speed multiplier, greater than 0 (e.g. 0.5, 2.0)"),
                    "volume": num("Clip volume 0.0–1.0"),
                    "opacity": num("Clip opacity 0.0–1.0 (video)"),
                    "x": num("Canvas placement, left edge from -1 to 1. Pass x, y, w and h together. A clip with no placement fills the canvas (0, 0, 1, 1); a negative x or y slides it off canvas"),
                    "y": num("Canvas placement, top edge from -1 to 1"),
                    "w": num("Canvas placement, width up to 1"),
                    "h": num("Canvas placement, height up to 1"),
                    "sourceIn": num("New source in-point (seconds)"),
                    "sourceOut": num("New source out-point (seconds), must be greater than sourceIn"),
                    "audioMuted": bool("Mute or unmute the clip's own audio (recording clips)"),
                    "camera": object("Recording clips: the camera for this clip, normalized 0–1 {x,y,w,h,cornerRadius,maskShape(none|circle|roundedRect|capsule),borderWidth,borderColor}. Left-out fields keep the current ones, so {x,y,w,h} moves and resizes it with the same look. Needs a pip or side_by_side layout"),
                    "resetCamera": bool("Recording clips: drop the clip's own camera and use the layout's again")
                 ],
                 required: ["projectId", "trackId", "clipId"]),

            tool("delete_range",
                 "Ripple-delete the span from..to on every unlocked track: clips are trimmed or split and later clips shift left. To remove a single clip, use delete_clip.",
                 properties: [
                    "projectId": str("Project UUID"),
                    "from": num("Range start in seconds"),
                    "to": num("Range end in seconds")
                 ],
                 required: ["projectId", "from", "to"]),

            tool("add_adjustment",
                 "Attach an extensible effect to a clip. Visual kinds: sepia, monochrome, brightness, contrast, saturation, colorControls, vibrance, hue, invert, vignette, gaussianBlur. To hide something on screen (an API key, an email), use gaussianBlur with a region: parameters radius plus x, y, w, h, all four together, as fractions of the frame (0 to 1) with the origin at the top-left, and start/end to limit it in time; without a region the whole layer is blurred. Audio kinds: audioPitch (params: cents or semitones), audioGain. Target a layer to e.g. sepia the camera while the background is black & white.",
                 properties: [
                    "projectId": str("Project UUID"),
                    "trackId": str("Track UUID"),
                    "clipId": str("Clip id"),
                    "kind": str("Effect kind (e.g. sepia, monochrome, audioPitch)"),
                    "target": strEnum("Layer the effect applies to", ["frame", "screen", "camera", "background", "audio"]),
                    "parameters": object("Effect parameters, e.g. {\"intensity\": 0.8}, {\"semitones\": -3} or a blur region {\"radius\": 20, \"x\": 0.1, \"y\": 0.2, \"w\": 0.4, \"h\": 0.1}"),
                    "start": num("Clip-relative start in seconds (optional, default whole clip)"),
                    "end": num("Clip-relative end in seconds (optional)")
                 ],
                 required: ["projectId", "trackId", "clipId", "kind"]),

            tool("update_adjustment",
                 "Update an existing effect on a clip. Pass only the fields to change (parameters, enabled, kind, target, start, end).",
                 properties: [
                    "projectId": str("Project UUID"),
                    "trackId": str("Track UUID"),
                    "clipId": str("Clip id"),
                    "adjustmentId": str("Adjustment UUID"),
                    "parameters": object("New effect parameters"),
                    "enabled": bool("Enable/disable the effect"),
                    "kind": str("New effect kind"),
                    "target": strEnum("Layer", ["frame", "screen", "camera", "background", "audio"]),
                    "start": num("Clip-relative start (seconds)"),
                    "end": num("Clip-relative end (seconds)")
                 ],
                 required: ["projectId", "trackId", "clipId", "adjustmentId"]),

            tool("remove_adjustment",
                 "Remove an effect from a clip by its adjustment id.",
                 properties: [
                    "projectId": str("Project UUID"),
                    "trackId": str("Track UUID"),
                    "clipId": str("Clip id"),
                    "adjustmentId": str("Adjustment UUID (from add_adjustment's [id=...] or get_project)")
                 ],
                 required: ["projectId", "trackId", "clipId", "adjustmentId"]),

            tool("clear_adjustments",
                 "Remove all effects from a clip.",
                 properties: [
                    "projectId": str("Project UUID"),
                    "trackId": str("Track UUID"),
                    "clipId": str("Clip id")
                 ],
                 required: ["projectId", "trackId", "clipId"]),


        ]
    }

    // MARK: - Music

    static var musicTools: [[String: Any]] {
        [
            tool("add_music",
                 "Compose instrumental background music and add it as an audio clip on the Music track at `at` (default 0). It is rendered on this Mac: no vocals, no licensing, same score and seed give the same sound. Without `duration` it runs to the end of the picture. Read get_captions to choose the mood. Pass a `style`, optionally with key, bpm, intensity and seed; another seed gives another piece. Or pass `code`: the body of a function (m, options) written with the score kit, documented in docs/FEATURES/MUSIC.md: m.tempo(bpm), m.key('A minor'), m.bars(fn), m.steps(t, count, beats, fn), m.triad(degree, octave, size), m.voiced(chord), m.bus({gain, pan, lowpass, highpass, reverb, delay}), m.active(t, level), and the instruments m.pad, m.strings, m.keys, m.pluck, m.bass, m.bell, m.kick, m.snare, m.hat, m.shaker, m.impact, m.riser, m.vinyl. Reuse a style with Score.styles.lofi(m, options) and add to it. It drops under speech in preview and export while the project has a transcript (run transcribe_project); the reply's speechDucking says if it does, and set_track ducking changes it. Takes a few seconds. Change it with update_music, its level with edit_clip volume. Or pass `file`, an absolute path to the user's own song: it is copied into the project and placed the same way, cut to `duration`.",
                 properties: [
                    "projectId": str("Project UUID"),
                    "at": num("Timeline start in seconds (default 0)"),
                    "duration": num("Seconds, 1 or more (default: to the end of the picture). Over 600 it is split into equal pieces of up to 600 s, placed back to back"),
                    "style": strEnum("Built-in score", MusicStyle.allCases.map(\.rawValue)),
                    "code": str("Custom score instead of a style"),
                    "file": str("Absolute path to an audio file to use instead of composing"),
                    "key": str("Key such as 'A minor', 'D dorian', 'C major'"),
                    "bpm": num("Tempo, 40-200"),
                    "intensity": num("How much plays at once, 0-1 (default 0.5)"),
                    "seed": num("Variation number (default 1)"),
                    "volume": num("Clip volume, 0-1 (default 0.25, a bed under a voice)"),
                    "ducking": num("Multiplier under speech, 0-1 (default 0.5). 1 turns it off. Applies to a new Music track")
                 ],
                 required: ["projectId"]),

            tool("update_music",
                 "Change a piece of music in place: renders it again and keeps its time and volume. Pass only what changes; a new seed gives a new take of the same style. Takes a few seconds. usePrevious swaps back to the piece it replaced at once.",
                 properties: [
                    "projectId": str("Project UUID"),
                    "trackId": str("Track UUID"),
                    "clipId": str("Clip id"),
                    "duration": num("Seconds, 1-600"),
                    "style": strEnum("Switch to a built-in score", MusicStyle.allCases.map(\.rawValue)),
                    "code": str("Custom score replacing the current one"),
                    "key": str("Key such as 'A minor'"),
                    "bpm": num("Tempo, 40-200"),
                    "intensity": num("How much plays at once, 0-1"),
                    "seed": num("Variation number"),
                    "usePrevious": bool("Swap with the piece this one replaced, without rendering; ignores the other options. Again to return")
                 ],
                 required: ["projectId", "trackId", "clipId"])
        ]
    }
}
