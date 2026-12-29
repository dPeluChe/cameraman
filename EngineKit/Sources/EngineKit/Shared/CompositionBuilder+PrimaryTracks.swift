//
//  CompositionBuilder+PrimaryTracks.swift
//  EngineKit
//
//  Primary video track and camera track construction for CompositionBuilder.
//

import Foundation
import AVFoundation
import os.log

extension CompositionBuilder {
    // MARK: - Primary Video Track

    /// Build the primary video track from all clips (recording clips get video,
    /// non-recording clips create gaps that the compositor fills)
    func buildPrimaryVideoTrack(
        into composition: AVMutableComposition,
        clips: [Project.TimelineClip],
        resolver: SourceResolver,
        resolveSources: SourcesForTake,
        assetCache: inout [String: AVAsset],
        cancellationCheck: CancellationCheck?
    ) async throws -> (AVMutableCompositionTrack, [StaticClipInfo]) {
        guard let videoTrack = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            throw CompositionBuilderError.failedToCreateTrack("video")
        }

        var currentTime = CMTime.zero
        var staticClips: [StaticClipInfo] = []

        for (index, clip) in clips.enumerated() {
            try await cancellationCheck?()

            switch clip.content {
            case .recording(let ref):
                // Insert actual video from source
                guard let sources = resolveSources(ref.takeId) else {
                    logger.warning("No sources for recording clip \(clip.id), skipping")
                    continue
                }

                let asset = try await resolveAsset(
                    path: sources.screen.path,
                    proxyPath: resolver.screenProxyPath,
                    resolver: resolver,
                    cache: &assetCache
                )

                let videoAssetTracks = try await asset.loadTracks(withMediaType: .video)
                guard let sourceTrack = videoAssetTracks.first else {
                    logger.warning("No video track in source for clip \(clip.id), skipping")
                    continue
                }

                let startTime = CMTime(seconds: ref.sourceIn, preferredTimescale: 600)
                let duration = CMTime(seconds: ref.sourceOut - ref.sourceIn, preferredTimescale: 600)

                try videoTrack.insertTimeRange(
                    CMTimeRangeMake(start: startTime, duration: duration),
                    of: sourceTrack,
                    at: currentTime
                )

                let effectiveDuration = applySpeedIfNeeded(
                    to: videoTrack, at: currentTime, duration: duration, speed: clip.speed
                )

                logger.debug("Video recording clip \(index + 1): \(ref.sourceIn)s-\(ref.sourceOut)s, speed \(clip.speed)x")
                currentTime = CMTimeAdd(currentTime, effectiveDuration)

            case .video(let ref):
                // Insert imported video
                let videoURL = resolver.projectDirectory.appendingPathComponent(ref.path)
                guard fileManager.fileExists(atPath: videoURL.path) else {
                    logger.warning("Imported video not found: \(videoURL.path)")
                    let gapDuration = CMTime(seconds: clip.duration, preferredTimescale: 600)
                    currentTime = CMTimeAdd(currentTime, gapDuration)
                    continue
                }

                let asset = AVAsset(url: videoURL)
                let videoAssetTracks = try await asset.loadTracks(withMediaType: .video)
                guard let sourceTrack = videoAssetTracks.first else {
                    logger.warning("No video track in imported video: \(ref.path)")
                    let gapDuration = CMTime(seconds: clip.duration, preferredTimescale: 600)
                    currentTime = CMTimeAdd(currentTime, gapDuration)
                    continue
                }

                let startTime = CMTime(seconds: ref.sourceIn, preferredTimescale: 600)
                let duration = CMTime(seconds: ref.sourceOut - ref.sourceIn, preferredTimescale: 600)

                try videoTrack.insertTimeRange(
                    CMTimeRangeMake(start: startTime, duration: duration),
                    of: sourceTrack,
                    at: currentTime
                )

                let effectiveDuration = applySpeedIfNeeded(
                    to: videoTrack, at: currentTime, duration: duration, speed: clip.speed
                )

                logger.debug("Video import clip \(index + 1): \(ref.sourceIn)s-\(ref.sourceOut)s")
                currentTime = CMTimeAdd(currentTime, effectiveDuration)

            case .image, .color:
                // Insert gap — compositor will render the image/color for this time range
                let gapDuration = CMTime(seconds: clip.duration, preferredTimescale: 600)
                let timeRange = CMTimeRangeMake(start: currentTime, duration: gapDuration)

                videoTrack.insertEmptyTimeRange(timeRange)

                staticClips.append(StaticClipInfo(clip: clip, timeRange: timeRange))

                logger.debug("Static clip \(index + 1): \(clip.duration)s at \(currentTime.seconds)s")
                currentTime = CMTimeAdd(currentTime, gapDuration)

            case .audio:
                // Audio clips don't belong in the primary video track, skip
                logger.debug("Skipping audio clip in primary track: \(clip.id)")
                continue
            }
        }

        return (videoTrack, staticClips)
    }

    // MARK: - Camera Track

    func buildCameraTrack(
        into composition: AVMutableComposition,
        clips: [Project.TimelineClip],
        allClips: [Project.TimelineClip],
        resolver: SourceResolver,
        resolveSources: SourcesForTake,
        assetCache: inout [String: AVAsset],
        cancellationCheck: CancellationCheck?
    ) async throws -> AVMutableCompositionTrack? {
        // Check if any recording clip has camera
        let hasCamera = clips.contains { clip in
            guard case .recording(let ref) = clip.content else { return false }
            return resolveSources(ref.takeId)?.camera != nil
        }
        guard hasCamera else { return nil }

        guard let camTrack = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            logger.warning("Failed to create camera track in composition")
            return nil
        }

        var currentTime = CMTime.zero

        // Iterate ALL primary clips to maintain sync with the video track
        for (index, clip) in allClips.enumerated() {
            try await cancellationCheck?()

            let clipDuration = CMTime(seconds: clip.duration, preferredTimescale: 600)

            guard case .recording(let ref) = clip.content else {
                // Non-recording clips: insert gap to maintain sync
                currentTime = CMTimeAdd(currentTime, clipDuration)
                continue
            }

            guard let sources = resolveSources(ref.takeId),
                  let cameraPath = sources.camera?.path else {
                // No camera for this clip — insert gap to keep sync
                currentTime = CMTimeAdd(currentTime, clipDuration)
                continue
            }

            let asset: AVAsset
            do {
                asset = try await resolveAsset(
                    path: cameraPath,
                    proxyPath: resolver.cameraProxyPath,
                    resolver: resolver,
                    cache: &assetCache
                )
            } catch {
                logger.warning("Camera asset unavailable for clip \(clip.id): \(error.localizedDescription)")
                currentTime = CMTimeAdd(currentTime, clipDuration)
                continue
            }

            do {
                let cameraAssetTracks = try await asset.loadTracks(withMediaType: .video)
                guard let sourceTrack = cameraAssetTracks.first else {
                    logger.warning("No camera video track for clip \(clip.id)")
                    currentTime = CMTimeAdd(currentTime, clipDuration)
                    continue
                }

                let startTime = CMTime(seconds: ref.sourceIn, preferredTimescale: 600)
                let duration = CMTime(seconds: ref.sourceOut - ref.sourceIn, preferredTimescale: 600)

                try camTrack.insertTimeRange(
                    CMTimeRangeMake(start: startTime, duration: duration),
                    of: sourceTrack,
                    at: currentTime
                )

                let effectiveDuration = applySpeedIfNeeded(
                    to: camTrack, at: currentTime, duration: duration, speed: clip.speed
                )

                logger.debug("Camera clip \(index + 1): \(ref.sourceIn)s-\(ref.sourceOut)s")
                currentTime = CMTimeAdd(currentTime, effectiveDuration)
            } catch {
                logger.warning("Camera clip \(index + 1) failed, skipping: \(error.localizedDescription)")
                currentTime = CMTimeAdd(currentTime, clipDuration)
            }
        }

        return camTrack
    }

}
