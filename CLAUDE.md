# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

**Cameraman** (first codename: Project Studio) is a macOS local-first screen recording and video editing application. It captures screen, camera, and audio as separate tracks, enables non-destructive editing, and exports to common video formats.

- **Platform:** macOS 13+ (Ventura required for ScreenCaptureKit system audio)
- **Language:** Swift 5.9 (building needs Xcode 16+, for WhisperKit's Swift 6 dependencies)
- **Architecture:** EngineKit (Swift Package) + SwiftUI App

## Entry Points

- **Xcode app project:** `CameramanApp/CameramanApp.xcodeproj` (scheme: `CameramanApp`)
- **EngineKit package:** `EngineKit/` (Swift Package)
- **MCP server package:** `MCPServer/` (Swift Package, binary `cameraman-mcp`) — MCP server reusing EngineKit: stdio standalone, loopback HTTP inside the app (`MCPHostService`); see `MCPServer/README.md`
- **Landing page (separate repo):** [`dPeluChe/cameraman-landing`](https://github.com/dPeluChe/cameraman-landing) — Astro 7 (static, en/es), deployed to [cameraman.dev](https://cameraman.dev) via Vercel. The static `docs/index.html` in this repo is the legacy GitHub Pages landing (superseded but kept for backwards compatibility).

## Build & Test Commands

All commands run from the `EngineKit/` directory:

```bash
# Build
swift build                      # Debug build
swift build -c release           # Release build

# Test
swift test                       # Run all tests
swift test --filter <TestClass>  # Run specific test class
swift test --parallel            # Run tests in parallel
```

Speed and memory before/after a perf change (`cameraman-bench`, on a copy of a library):

```bash
CAMERAMAN_PROJECTS_DIR=<library copy> ./scripts/bench.sh <projectId>
```

ffmpeg (LGPL, opens MKV/WebM/AVI…) is built by `make ffmpeg` (`scripts/build-ffmpeg.sh`) into
`Vendor/ffmpeg/ffmpeg` (git-ignored) and embedded and signed by `scripts/embed-mcp.sh`. Debug falls back to Homebrew's.

App (agents and scripts): build inside the repo so each worktree keeps its own copy and it goes with the worktree,
not into the global `~/Library/Developer/Xcode/DerivedData`:

```bash
xcodebuild -project CameramanApp/CameramanApp.xcodeproj -scheme CameramanApp -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath build/dd build
```

Release: `make release` checks, builds with Developer ID, verifies, packages, notarizes, cleans up and installs in
`/Applications`. It uploads to Apple and replaces the installed app, so run it only when asked. It never publishes.
See `docs/RELEASE.md`.

Commits in this repo are authored with `antonio@dpeluche.dev` (set in the repo's git config).

Remove a worktree with `git worktree remove`, so its `build/` and `.build/` go with it.

## Recording Output

Recordings are saved under Application Support (`AppDirectories.recordings`):

`~/Library/Application Support/Cameraman/Recordings/recording_<ISO8601>/` (Debug builds: `Cameraman-Debug`)

The app is not sandboxed since the 0.8 line, 0.7.x test builds included (it runs the user's agent CLIs). On first launch it moves data from the old
container `~/Library/Containers/<bundle id>/Data` (`ContainerMigration`).

The recording produces separate track files:

- `screen.mov`
- `camera.mov`
- `system_audio.m4a`
- `mic_audio.m4a`

## Permissions / Entitlements

Hardened runtime (no App Sandbox), distributed as a notarized DMG. Camera and microphone need entitlements:

- `CameramanApp/CameramanApp.entitlements`
  - `com.apple.security.device.camera`
  - `com.apple.security.device.audio-input`

## Architecture

### Module Structure (EngineKit/Sources/EngineKit/)

```
Capture/        - Screen/camera recording (CaptureEngine, CameraEngine, Recorder)
                - Permissions (PermissionManager), hotkeys (HotkeyManager)
                - Telemetry (TelemetryRecorder, TelemetryParser, TelemetrySync)
                - Recording quality presets (RecordingQuality)

Editor/         - Non-destructive editing model (EditorModel + EditorModel+SegmentOps)
                - Overlays: arrows, rectangles, text (OverlayEngine)
                - Canvas layouts: PiP, side-by-side (CanvasLayout)

Preview/        - Playback with edits applied (PreviewEngine)
                - Composition building (PreviewComposition + PreviewComposition+StaticClips)
                - Proxy generation for smooth preview (ProxyGenerator)
                - Thumbnail/waveform caching (ThumbnailCache, LRU eviction)
                - Zoom rendering (applyZoom, applyZoomTransform in PreviewRenderer)

Export/         - Async video rendering (ExportEngine, VideoExportSession)
                - GIF export (GIFExportSession): the video export at the GIF's size and fps (no audio), then ffmpeg
                  palettegen/paletteuse; ImageIO (keeps every frame until finalize) only without ffmpeg
                - Presets: web_1080_h264, portrait, HEVC, animated_gif
                - Per-track audio/video mute state in exports
                - Loudness/: LoudnessMeter (BS.1770 LUFS, true peak), PeakLimiter, LoudnessNormalizer (second pass on the
                  finished file, picture copied, sound re-encoded); LoudnessTarget (web −14, podcast −16, broadcast −23)

Zoom/           - Auto-zoom pipeline:
                  DwellDetector → detects cursor pauses (>300ms) as zoom candidates
                  ZoomSuggestionEngine → combines click + dwell into suggestions
                  ZoomPlanGenerator → converts suggestions to keyframed zoom events
                  ZoomSectionController → per-segment zoom config management
                - Easing functions (ZoomEasing)
                - Types: ZoomKeyframe, ZoomEvent, ZoomPlan, ZoomSuggestion

Transcription/  - On-device STT via WhisperKit (CoreML/ANE, Apple Silicon only;
                  TranscriptionEngine + WhisperKitTranscriber, runtime-gated)
                - SRT/VTT caption generation

Intelligence/   - AI service interface (AIService actor)
                - Local analysis: silence detection, chapter suggestion

Motion/         - Code-built animations to transparent video: MotionRenderer (WKWebView seek → HEVC alpha),
                  MotionAdapter (seek contract for CSS/GSAP pages), MotionTemplates (lower third, stat, bar chart, title);
                  @MainActor + WebKit, an exception to "UI-free". See docs/FEATURES/MOTION.md

Music/          - Instrumental music from code: ScoreKit (JS library + styles), MusicRenderer (Web Audio offline → AAC),
                  EditorModel+Music (render + place, shared by the editor and MCP),
                  MusicSource sidecar. @MainActor + WebKit, same exception as Motion. See docs/FEATURES/MUSIC.md

Agent/          - In-app assistant: AgentBackend (one interface per agent CLI), ClaudeCodeBackend (runs the user's
                  `claude -p` with stream-json and the in-app MCP server as its only tools).
                  See docs/RESEARCH/IN_APP_AGENT_2026-11.md

Shared/         - HeadlessPage (off-screen page with per-step deadlines, for renderers built on a web page)
                - RenderedAssets + RenderSource (renders kept in project assets, their sidecars and cleanup)
                - AudioMixBuilder (per-track volume/mute for preview + export, incl. video-clip audio)
                - CompositionBuilder+VideoOverlayTracks (imported video rows: frames + embedded audio)
                - CompositionBuilder (AVComposition from multi-track timeline)
                - MaskedVideoCompositor (custom AVVideoCompositing: PiP masks, zoom, overlays, per-layer adjustments)
                - CompositorRenderers (mask, background, static content, video effects)
                - AdjustmentRenderer (CoreImage filter chain for clip/layer effects: sepia, B&W, color, blur…)
                - AudioAdjustmentTap (MTAudioProcessingTap + AUNewTimePitch: voice pitch shift)
                - OverlayRenderer (arrow, rect, line, text overlay shapes)
                - SharedRenderContext (one Metal CIContext, no intermediate cache, for the compositor and GIF export)
                - VoiceIsolation (AUSoundIsolation on the mic, rendered once into cache/voice/, read while the switch is on)
                - MediaConverter + ProjectLibrary.stageMedia (rewraps files macOS can't open into .mov with ffmpeg)
                - FrameGrab (AVAssetImageGenerator reads with a deadline and cancellation; use it for every frame read)

Infrastructure/ - Logging (LoggingSystem), crash reporting (CrashReporter)

Store/          - Project persistence (ProjectStore, summary cache with mod-date invalidation)
                - Project merge (ProjectStore+Merge: B appended after A, media copied, times offset)
                - Portable bundles (ProjectStore+Bundle: export/import .cameramanproject folders)
                - Empty projects (createEmptyProject: import-only editing, no recording)
Queue/          - Background job orchestration (JobQueue)
Library/        - Project listing, search, tags (ProjectLibrary)
Models/         - Core types: Project, Job, Overlay, MediaItem, ZoomConfiguration
                - Timeline: TimelineTrack, TimelineClip, ClipContent (recording/image/video/audio/color)
                - Clip refs: RecordingClipRef, ImageClipRef, VideoClipRef, AudioClipRef, ColorClipRef
                - Effects: Adjustment/AdjustmentKind/AdjustmentTarget on TimelineClip (Project+Adjustment),
                  flattened to AdjustmentConfig (visual) / AudioAdjustmentSpec (audio) for rendering
                - Legacy compat: Timeline.Segment (computed from primary track clips)
```

### Key Design Patterns

1. **Non-destructive editing:** All edits stored in `project.json` metadata; source files never modified
2. **Multi-track timeline:** Typed tracks (primary/video/audio) contain universal clips; ClipContent enum supports recording, image, video, audio, color. Primary track holds recording segments; overlay tracks hold B-roll, images, music. Backward-compatible `segments` accessor on Timeline
3. **Job-based processing:** Export, transcription, proxy generation run as async background jobs
4. **Actor model:** `CaptureEngine`, `CameraEngine`, `PreviewEngine`, `ThumbnailCache` use Swift actors for thread-safe state
5. **Engine/UI separation:** EngineKit exposes stable API; UI layer is replaceable
6. **Zoom pipeline:** Telemetry → Parser (click windows) + DwellDetector (pauses) → ZoomSuggestionEngine (merge/dedup) → ZoomPlanGenerator (keyframes with easing) → PreviewRenderer (frame transform)
7. **Per-track audio:** AudioMixBuilder constructs AVMutableAudioMix with independent volume/mute per track (recording tracks + imported audio clip tracks); used in both preview and export

### Project File Structure

```
Projects/<project_id>/
├── project.json           # Metadata, timeline, overlays, canvas settings
├── sources/               # Raw recordings (screen.mov, camera.mov, audio)
├── telemetry/             # cursor.jsonl, keys.jsonl
├── proxies/               # Low-res versions for preview
├── assets/                # Imported media, rendered motion/music
├── cache/                 # Thumbnails, waveforms, voice/ (isolated mic)
├── renders/               # Export outputs
└── transcript/            # transcript.json, captions.srt/.vtt
```

### App-Side Key Components (App/Sources/Cameraman/)

```
CameramanApp.swift       - Entry point, Window scenes (single-instance via WindowID)
AppNavigation.swift      - Main split view: sidebar (project list) + detail (editor)
ProjectEditor.swift      - @MainActor wrapper around EditorModel with undo/redo stack
ProjectEditorView.swift  - 3-panel layout: left (settings) + center (preview+timeline) + right (inspector)
PreviewPlayerViewModel   - AVPlayer management, playback rate, per-track volume sliders
TimelineView.swift       - Timeline: tracks, clips with snap/trim/split, playhead, ruler
                           (TimelineRulerView), pinned label column, fit-based zoom
FeatureFlags.swift       - Hidden defaults-backed switches (e.g. feature.autoZoom, default off)
Theme/AppColor.swift     - Semantic color palette + Color(light:dark:) (see docs/UI_THEMING.md)
Theme/AppAppearance.swift- System/Light/Dark preference (Preferences → General); applied via NSApp.appearance
Theme/DesignSystem.swift - Spacing/Radius/ModalSize scales + .sectionCard()/.modalFrame() (see docs/UI_THEMING.md)
Theme/UIComponents.swift - Shared components: SettingsSection, SheetHeader, EmptyStateView
MergeProjectSheet.swift  - Picker for "Merge Into New Project…"
RecordingControlView     - Recording window: source selector, options, start/stop
ScreenAreaSelector.swift - Full-screen overlay for area selection (KeyablePanel + AreaHighlightController)
ExportView/ViewModel     - Export UI with preset selection, GIF options, progress monitoring
```

### Window Architecture

- `Window("Projects", id: WindowID.mainEditor)` — single-instance main editor
- `Window("Recording", id: WindowID.recordingControls)` — single-instance recording controls
- `WindowID` enum centralizes all window identifiers

## Concurrency Model

- Use `async/await` for all I/O operations
- `actor` for mutable shared state (see `AIService`)
- Engine code should be UI-free (no `@MainActor`)

## Error Handling

Use `EngineKitError` enum with context (file paths, timestamps, drift amounts). Distinguish recoverable vs fatal errors for job system.

## Related Documentation

Root-level (open-source basics):

- `README.md` - Public-facing overview, install, build, contribution pointers
- `CONTRIBUTING.md` - Contributor guide: setup, conventions, PR flow
- `LICENSE` - MIT

Inside `docs/`:

- `docs/DEV_ONBOARDING.md` - **Start here** — architecture, setup, key patterns
- `docs/RELEASE.md` - Release process: `make release`, setup, failures
- `docs/PRIVACY_POLICY.md` - What stays on the Mac and what the optional assistant sends
- `docs/UI_THEMING.md` - Color/theming rules: `AppColor` semantic palette, adapt-vs-fixed decision rule (app follows system appearance, no lock)
- `docs/PRD.md` - Product requirements, user flows, MVP scope
- `docs/TECH_SPEC.md` - API contracts, data schemas, sync strategy
- `docs/TASK_TODO.md` - Pending features and improvements
- `docs/TASK_COMPLETED/` - Completed work by session (YYMM.md format)
- `docs/CHANGELOG.md` - Version changelog (the current version is in `README.md`)
- `docs/ARCHIVED/` - Historical docs (recovery summaries, validation reports)
