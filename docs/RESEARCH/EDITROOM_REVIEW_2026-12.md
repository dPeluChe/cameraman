# Editroom review (2026-12-01)

[robbietilton/Editroom](https://github.com/robbietilton/Editroom): a free, MIT, Swift macOS video editor
(about 43k lines, 1.5k stars, macOS 14+, Apple silicon). It edits camera footage; we record the screen and
camera and then edit. Read at commit `3315351`: the README, file headers and the parts named below, not every
line. Its 7.5 MB app has one dependency (Sparkle) and ships a 4.6 MB LGPL ffmpeg.

## Performance and memory

| What Editroom does | Where | Us today | Worth it |
|---|---|---|---|
| One shared Metal `CIContext` per color mode, `cacheIntermediates: false` | `TimelineCompositor.swift` | `MaskedVideoCompositor` makes its own `CIContext` with default caching, and AVFoundation makes a new compositor on every `videoComposition` swap (audit item 10) | Yes, cheap |
| Fingerprints the audio side and the video side separately: a mute, gain or marker edit builds no video composition and never reassigns `videoComposition` on a playing item | `PlaybackEngine.rebuild` | `updateProject` has a structural check and a levels-only path; every other change rebuilds the video composition and seeks | Yes, extend our checks |
| Sound plays as a continuous `AVSampleBufferAudioRenderer` stream per track on one synchronizer, so an edit while playing never stops the sound | `AudioStream.swift` | Sound comes from the `AVPlayerItem`; a rebuild pauses and seeks | Later, large |
| `automaticallyWaitsToMinimizeStalling = false` on the picture player | `PlaybackEngine.swift:51` | Default | Try, measure |
| Background indexing (scrub frames, tags, transcripts) waits while any timeline plays, without polling | `ReadGuard.swift` (`PlaybackGate`) | Thumbnails, proxies and transcription run during playback | Yes |
| Long blocking reads on their own threads, a few at a time, never on the cooperative pool | `ReadGuard.swift` (`BlockingWork`) | Some `AVAssetReader` loops run inside `Task`s | Yes, audit |
| A stall guard ends a read that stops giving samples (a file moved by Dropbox mid-read); `AVAssetImageGenerator` replaced by `AVAssetReader` because it can hang forever in CoreMedia's seek path (their issue #28) | `ReadGuard.swift` | `AVAssetImageGenerator` in 6 files (thumbnails, project thumbnail, frame extractor) | Yes, for thumbnails |
| Scrub frames: 12 a second, HEIC, one file per video, memory-mapped (`.alwaysMapped`), decoded only when drawn | `ScrubCache.swift` | Proxies and the player's own seeks | Later; our 4K screen recordings are long-GOP, the case it solves |
| `CVPixelBufferPool` for every frame made outside AVFoundation; `autoreleasepool` around per-frame encode | `PlaybackEngine`, `Reverser`, `ScrubCache` | Motion uses a pool; GIF export makes a `CIContext` per frame (audit item 6) | Yes, GIF |
| Generators sized to their use (`maximumSize` 400×240 for tiles, 1920 for the viewer) and tolerance set per use | `MediaStore.swift` | Sized, tolerance mostly default | Check |

## Build and release

- Standard build settings (whole-module Release, `-Onone` Debug): the small size comes from few dependencies,
  not flags. Ours is universal (arm64 + x86_64) and links WhisperKit.
- ffmpeg is built by a script with only what it needs (`--disable-everything`, a list of demuxers and decoders,
  VideoToolbox encoders, `-Os -flto -dead_strip`), and the script fails if a local path (`/Users/…`) leaked
  into the binary.
- `release.sh` archives, exports with Developer ID, signs the nested ffmpeg again **with a secure timestamp**
  (notarization refuses one signed on copy without it), signs the app again around it, notarizes, staples, and
  builds the DMG. It builds in `~/Library/Caches`, outside Dropbox: extended attributes there make codesign fail.
- `publish.sh` makes the GitHub Release and updates the Sparkle feed.

## Testing

The app binary has headless modes: `--selftest` (import a folder, build a multi-track edit, export MP4 and WAV),
`--bench` (frames a second the preview makes from 4K clips, alone and as picture-in-picture),
`--format-check` (imports test clips with six known color patches in SDR, HLG, PQ and Apple Log, and compares
playback, thumbnail and export frames to the expected colors), `--enhance-check` (Voice Isolation measured
against the original). Numbers, not eyes.

## Process

Each redesign starts as an HTML mock in `design/` (markers, clip colours, accent, first launch), committed with
its screenshot.

## What we adopt

For 0.8: loudness targets on export, Voice Isolation, opening formats macOS can't through ffmpeg, and a look at
an on-device (Apple Foundation Models) mode. The rest is in `TASK_TODO.md` under "Editroom review follow-ups".
