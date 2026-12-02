//
//  GIFExportSession.swift
//  EngineKit
//
//  Created by Ralphy on 2026-01-19.
//

import Foundation
import AVFoundation
import CoreGraphics
import CoreImage
import ImageIO
import UniformTypeIdentifiers

extension ExportEngine {
    /// A GIF goes through the video export first, at the GIF's size and frame rate, so it has everything the video
    /// has (camera, layout, zoom, overlays, subtitles, watermark). Its frames are then added to the GIF one at a
    /// time, so memory stays flat however long it is.
    func performGIFExport(
        jobId: JobId,
        projectId: ProjectId,
        project: Project,
        preset: ExportPreset,
        options: ExportOptions
    ) async {
        let startTime = Date()
        let primarySources = project.primarySources ?? Project.Sources(
            screen: Project.Sources.MediaTrack(
                path: "",
                fps: 60,
                size: Project.Sources.Size(w: project.canvas.format.w, h: project.canvas.format.h)
            )
        )
        var intermediateURL: URL?
        var partialGIF: URL?
        defer { if let intermediateURL { try? fileManager.removeItem(at: intermediateURL) } }

        do {
            let projectDirectory = try await projectStore.projectDirectoryURL(for: projectId)
            let outputDirectory = projectDirectory.appendingPathComponent("renders", isDirectory: true)
            try fileManager.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
            let timestamp = ISO8601DateFormatter().string(from: Date())
            let outputURL = outputDirectory.appendingPathComponent(options.resolvedFilename(fileExtension: "gif", timestamp: timestamp))
            logger.info("Output GIF file: \(outputURL.lastPathComponent)")
            partialGIF = outputURL

            try await checkCancellation(jobId: jobId)
            await updateExportStage(jobId: jobId, stage: .validation, progress: 0.02)
            if project.timeline.duration > 30.0 {
                logger.warning("GIF export duration (\(project.timeline.duration)s) exceeds recommended maximum of 30s. File may be very large.")
            }

            try await checkCancellation(jobId: jobId)
            await updateExportStage(jobId: jobId, stage: .compositionBuilding, progress: 0.1)
            let compositionResult = try await buildExportComposition(project: project, projectDirectory: projectDirectory, jobId: jobId)
            // A GIF has no sound; mixing it would cost the export as much as the picture.
            for track in compositionResult.composition.tracks(withMediaType: .audio) {
                compositionResult.composition.removeTrack(track)
            }

            let gifOptions = options.gifOptions ?? .default
            let frameRate = gifOptions.frameRate ?? preset.output.fps
            let size = Self.gifSize(canvasWidth: project.canvas.format.w, canvasHeight: project.canvas.format.h,
                                    maxSize: gifOptions.maxSize ?? preset.output.width)
            let videoPreset = ExportPreset(
                id: "gif_source",
                name: "GIF source",
                output: .init(width: size.width, height: size.height, fps: frameRate, codec: "h264", bitrateMbps: 0, audioBitrateKbps: 0),
                options: .init(burnCaptions: preset.options.burnCaptions, includeCursorHighlight: false)
            )

            try await checkCancellation(jobId: jobId)
            await updateExportStage(jobId: jobId, stage: .videoCompositionSetup, progress: 0.2)
            let videoComposition = try await buildExportVideoComposition(
                project: project, preset: videoPreset, options: options, compositionResult: compositionResult,
                primarySources: primarySources, projectDirectory: projectDirectory
            )
            let videoURL = outputDirectory.appendingPathComponent(".gif-source-\(UUID().uuidString).mp4")
            intermediateURL = videoURL
            let session = try await configureExportSession(
                composition: compositionResult.composition, videoComposition: videoComposition, outputURL: videoURL,
                preset: videoPreset, project: project, projectId: projectId, compositionResult: compositionResult, options: options
            )

            try await checkCancellation(jobId: jobId)
            await runExportSession(session, jobId: jobId)
            _ = try verifyExportOutput(session, outputURL: videoURL)

            try await checkCancellation(jobId: jobId)
            await updateExportStage(jobId: jobId, stage: .writingGIF, progress: 0.95)
            let encoded = await encodeGIFWithFFmpeg(from: videoURL, to: outputURL, loopCount: gifOptions.loopCount, dither: gifOptions.dither, jobId: jobId)
            // A cancel stops ffmpeg too; it must not fall through to ImageIO.
            try await checkCancellation(jobId: jobId)
            if !encoded {
                try await writeGIF(from: videoURL, to: outputURL, frameRate: frameRate, loopCount: gifOptions.loopCount, jobId: jobId)
            }

            await updateExportStage(jobId: jobId, stage: .verification, progress: 0.97)
            let fileSize = (try? fileManager.attributesOfItem(atPath: outputURL.path)[.size] as? UInt64) ?? 0
            guard fileSize > 0 else { throw ExportError.outputFileEmpty }
            partialGIF = nil

            await updateExportStage(jobId: jobId, stage: .cleanup, progress: 0.99)
            let result = ExportResult(outputURL: outputURL, fileSize: fileSize,
                                      duration: compositionResult.composition.duration.seconds, preset: preset)
            logExportSummary(jobId: jobId, result: result, duration: Date().timeIntervalSince(startTime))
            await jobQueue.completeJob(jobId: jobId)
            await cleanupExport(jobId: jobId)
        } catch {
            if let partialGIF { try? fileManager.removeItem(at: partialGIF) }
            let currentStage = exportStages[jobId] ?? .validation
            logExportError(jobId: jobId, error: error, stage: currentStage)
            let jobError = Job.JobError(
                code: "GIF_EXPORT_FAILED",
                message: error.localizedDescription,
                details: ["original_error": .string(String(describing: error))],
                recoverable: false
            )
            await jobQueue.failJob(jobId: jobId, error: jobError)
            await cleanupExport(jobId: jobId)
        }
    }

    /// The canvas shape with its longer side at `maxSize`; even sides, as H.264 needs.
    static func gifSize(canvasWidth: Int, canvasHeight: Int, maxSize: Int) -> (width: Int, height: Int) {
        let longer = Double(max(canvasWidth, canvasHeight, 1))
        let scale = min(1, Double(maxSize) / longer)
        let even = { (side: Int) in max(2, Int((Double(side) * scale).rounded()) & ~1) }
        return (even(canvasWidth), even(canvasHeight))
    }

    /// Per-frame delays in hundredths of a second (all a GIF can hold) that add up to the real duration: 15 fps is
    /// 7, 7, 6, 7, 7, 6… instead of 6 every frame, which played 11% fast.
    static func gifDelays(frameRate: Int, frames: Int) -> [Int] {
        (0..<frames).map { index in
            let end = Int((Double(index + 1) * 100 / Double(frameRate)).rounded())
            let start = Int((Double(index) * 100 / Double(frameRate)).rounded())
            return end - start
        }
    }

    /// ffmpeg in two passes (one palette for the whole GIF, then the frames): about 100 MB however long the GIF is,
    /// and better colors. False when there is no ffmpeg or it fails; ImageIO then writes it.
    /// Our `loopCount` counts plays (0 forever, 1 once); ffmpeg's `-loop` counts repeats (0 forever, -1 none).
    static func ffmpegLoop(_ loopCount: Int) -> Int {
        if loopCount <= 0 { return 0 }
        return loopCount == 1 ? -1 : loopCount - 1
    }

    private func encodeGIFWithFFmpeg(from videoURL: URL, to outputURL: URL, loopCount: Int, dither: Bool, jobId: JobId) async -> Bool {
        guard let ffmpeg = MediaConverter.ffmpeg else { return false }
        let palette = videoURL.deletingPathExtension().appendingPathExtension("png")
        defer { try? fileManager.removeItem(at: palette) }
        await updateExportStage(jobId: jobId, stage: .writingGIF, progress: 0.95)
        let paletteMade = await MediaConverter.run(ffmpeg, [
            "-i", videoURL.path, "-vf", "palettegen=stats_mode=full", "-frames:v", "1", "-update", "1", palette.path
        ])
        guard paletteMade else { return false }
        await updateExportStage(jobId: jobId, stage: .writingGIF, progress: 0.96)
        let written = await MediaConverter.run(ffmpeg, [
            "-i", videoURL.path, "-i", palette.path,
            "-lavfi", "paletteuse=dither=\(dither ? "sierra2_4a" : "none")",
            "-loop", String(Self.ffmpegLoop(loopCount)), "-f", "gif", outputURL.path
        ])
        if !written && !Task.isCancelled {
            logger.warning("ffmpeg could not write the GIF; using ImageIO")
            try? fileManager.removeItem(at: outputURL)
        }
        return written
    }

    /// ImageIO keeps every frame until it finalizes the file (about 2.8 MB a frame at 800 px), so this is the fallback.
    private func writeGIF(from videoURL: URL, to outputURL: URL, frameRate: Int, loopCount: Int, jobId: JobId) async throws {
        let asset = AVURLAsset(url: videoURL)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw ExportError.noVideoTrack }
        let duration = try await asset.load(.duration).seconds
        let expected = max(1, Int((duration * Double(frameRate)).rounded(.up)))
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else {
            throw ExportError.exportFailed("Could not read the GIF's frames: \(reader.error?.localizedDescription ?? "unknown")")
        }
        defer { reader.cancelReading() }

        // A destination may receive fewer frames than it was told to expect.
        guard let destination = CGImageDestinationCreateWithURL(outputURL as CFURL, UTType.gif.identifier as CFString, expected, nil) else {
            throw ExportError.exportFailed("Failed to create GIF destination")
        }
        // Played once: no loop block at all, since viewers read a count of 1 as one more play.
        if loopCount != 1 {
            CGImageDestinationSetProperties(destination, [
                kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: loopCount]
            ] as CFDictionary)
        }

        let delays = Self.gifDelays(frameRate: frameRate, frames: expected + 1)
        var written = 0
        while let sample = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            autoreleasepool {
                guard let pixels = CMSampleBufferGetImageBuffer(sample) else { return }
                let image = CIImage(cvPixelBuffer: pixels)
                guard let frame = SharedRenderContext.context.createCGImage(image, from: image.extent) else { return }
                let delay = Double(delays[min(written, delays.count - 1)]) / 100
                CGImageDestinationAddImage(destination, frame, [
                    kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay, kCGImagePropertyGIFUnclampedDelayTime: delay]
                ] as CFDictionary)
                written += 1
            }
            if written % 10 == 0 {
                let share = min(1, Double(written) / Double(expected))
                await updateExportStage(jobId: jobId, stage: .writingGIF, progress: 0.95 + share * 0.02)
            }
        }
        if reader.status == .failed {
            throw ExportError.exportFailed("Reading the GIF's frames failed: \(reader.error?.localizedDescription ?? "unknown")")
        }
        guard written > 0, CGImageDestinationFinalize(destination) else {
            throw ExportError.exportFailed("Failed to finalize GIF")
        }
        logger.debug("GIF written: \(written) frames")
    }
}
