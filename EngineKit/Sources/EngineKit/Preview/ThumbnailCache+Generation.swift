//
//  ThumbnailCache+Generation.swift
//  EngineKit
//
//  Thumbnail and waveform generation from the project's media.
//

import Foundation
import AVFoundation
import CoreGraphics

extension ThumbnailCache {
    func generateThumbnail(at time: TimeInterval, for project: Project) async throws -> CachedThumbnail {
        guard let sources = project.primarySources else {
            throw CacheError.mediaFileNotFound("No sources found")
        }
        let screenPath = sources.screen.path

        guard FileManager.default.fileExists(atPath: screenPath) else {
            throw CacheError.mediaFileNotFound(screenPath)
        }

        let asset = AVURLAsset(url: URL(fileURLWithPath: screenPath))
        let imageGenerator = AVAssetImageGenerator(asset: asset)
        imageGenerator.appliesPreferredTrackTransform = true
        imageGenerator.maximumSize = CGSize(
            width: configuration.thumbnailWidth,
            height: configuration.thumbnailHeight
        )

        let cmTime = CMTime(seconds: time, preferredTimescale: 600)

        do {
            let cgImage = try await FrameGrab.image(imageGenerator, at: cmTime)
            let imageData = try cgImage.pngData()
            return CachedThumbnail(time: time, imageData: imageData, width: cgImage.width, height: cgImage.height)
        } catch {
            throw CacheError.thumbnailGenerationFailed(error.localizedDescription)
        }
    }

    func generateWaveform(for trackPath: String) async throws -> CachedWaveform {
        guard FileManager.default.fileExists(atPath: trackPath) else {
            throw CacheError.mediaFileNotFound(trackPath)
        }

        let asset = AVURLAsset(url: URL(fileURLWithPath: trackPath))

        do {
            let audioTracks = try await asset.loadTracks(withMediaType: .audio)
            guard let audioTrack = audioTracks.first else {
                throw CacheError.waveformGenerationFailed("No audio track found")
            }

            let duration = try await asset.load(.duration).seconds
            let assetReader = try AVAssetReader(asset: asset)
            let readerOutput = AVAssetReaderTrackOutput(
                track: audioTrack,
                outputSettings: [
                    AVFormatIDKey: kAudioFormatLinearPCM,
                    AVLinearPCMBitDepthKey: 16,
                    AVLinearPCMIsBigEndianKey: false,
                    AVLinearPCMIsFloatKey: false,
                    AVLinearPCMIsNonInterleaved: false
                ]
            )
            assetReader.add(readerOutput)
            assetReader.startReading()

            var samples: [Float] = []
            let targetSampleCount = configuration.waveformResolution
            let samplesPerChunk = max(1, Int(duration * 44100) / targetSampleCount)
            var chunkSamples: [Int16] = []

            while let sampleBuffer = readerOutput.copyNextSampleBuffer() {
                guard let dataBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { continue }

                var totalLength = 0
                var dataPointer: UnsafeMutablePointer<Int8>?
                let result = CMBlockBufferGetDataPointer(dataBuffer, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &totalLength, dataPointerOut: &dataPointer)

                guard result == noErr, let pointer = dataPointer else { continue }

                let int16Pointer = pointer.withMemoryRebound(to: Int16.self, capacity: totalLength / 2) { $0 }

                for i in 0..<(totalLength / MemoryLayout<Int16>.size) {
                    chunkSamples.append(int16Pointer[i])

                    if chunkSamples.count >= samplesPerChunk {
                        let sumOfSquares = chunkSamples.reduce(0.0) { $0 + Double($1) * Double($1) }
                        let rms = sqrt(sumOfSquares / Double(chunkSamples.count))
                        samples.append(Float(rms / Double(Int16.max)))
                        chunkSamples.removeAll()
                        if samples.count >= targetSampleCount { break }
                    }
                }
                if samples.count >= targetSampleCount { break }
            }

            if !chunkSamples.isEmpty && samples.count < targetSampleCount {
                let sumOfSquares = chunkSamples.reduce(0.0) { $0 + Double($1) * Double($1) }
                let rms = sqrt(sumOfSquares / Double(chunkSamples.count))
                samples.append(Float(rms / Double(Int16.max)))
            }

            if samples.isEmpty { samples = Array(repeating: 0.0, count: targetSampleCount) }

            return CachedWaveform(samples: samples, duration: duration, sampleRate: Double(samples.count) / duration)
        } catch {
            throw CacheError.waveformGenerationFailed(error.localizedDescription)
        }
    }
}
