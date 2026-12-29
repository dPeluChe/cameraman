//
//  ThumbnailCache+Disk.swift
//  EngineKit
//
//  Disk persistence for the thumbnail and waveform caches.
//

import Foundation
import AVFoundation
import CoreGraphics

extension ThumbnailCache {
    func createCacheDirectories() {
        guard projectDirectory != nil else { return }
        if let thumbnailDir = cacheDirectory, !FileManager.default.fileExists(atPath: thumbnailDir) {
            try? FileManager.default.createDirectory(atPath: thumbnailDir, withIntermediateDirectories: true, attributes: nil)
        }
        if configuration.enableWaveformCache, let waveformDir = waveformCacheDirectory, !FileManager.default.fileExists(atPath: waveformDir) {
            try? FileManager.default.createDirectory(atPath: waveformDir, withIntermediateDirectories: true, attributes: nil)
        }
    }

    func saveThumbnailToDisk(_ thumbnail: CachedThumbnail, at time: TimeInterval) throws {
        guard let cacheDir = cacheDirectory else { throw CacheError.cacheDirectoryNotAccessible }
        let filePath = (cacheDir as NSString).appendingPathComponent(String(format: "thumbnail_%.3f.png", time))
        try thumbnail.imageData.write(to: URL(fileURLWithPath: filePath))
    }

    func loadThumbnailFromDisk(at time: TimeInterval) throws -> CachedThumbnail {
        guard let cacheDir = cacheDirectory else { throw CacheError.cacheDirectoryNotAccessible }
        let filePath = (cacheDir as NSString).appendingPathComponent(String(format: "thumbnail_%.3f.png", time))
        guard FileManager.default.fileExists(atPath: filePath) else {
            throw CacheError.thumbnailGenerationFailed("Thumbnail not found in cache")
        }
        let imageData = try Data(contentsOf: URL(fileURLWithPath: filePath))
        return CachedThumbnail(time: time, imageData: imageData, width: configuration.thumbnailWidth, height: configuration.thumbnailHeight)
    }

    func saveWaveformToDisk(_ waveform: CachedWaveform, for trackPath: String) throws {
        guard let cacheDir = waveformCacheDirectory else { throw CacheError.cacheDirectoryNotAccessible }
        let fileName = ((trackPath as NSString).lastPathComponent as NSString).deletingPathExtension + "_waveform.json"
        let filePath = (cacheDir as NSString).appendingPathComponent(fileName)
        let json: [String: Any] = ["samples": waveform.samples, "duration": waveform.duration, "sampleRate": waveform.sampleRate]
        let jsonData = try JSONSerialization.data(withJSONObject: json, options: [.withoutEscapingSlashes])
        try jsonData.write(to: URL(fileURLWithPath: filePath))
    }

    func loadWaveformFromDisk(for trackPath: String) throws -> CachedWaveform {
        guard let cacheDir = waveformCacheDirectory else { throw CacheError.cacheDirectoryNotAccessible }
        let fileName = ((trackPath as NSString).lastPathComponent as NSString).deletingPathExtension + "_waveform.json"
        let filePath = (cacheDir as NSString).appendingPathComponent(fileName)
        guard FileManager.default.fileExists(atPath: filePath) else {
            throw CacheError.waveformGenerationFailed("Waveform not found in cache")
        }
        let jsonData = try Data(contentsOf: URL(fileURLWithPath: filePath))
        let json = try JSONSerialization.jsonObject(with: jsonData) as? [String: Any]
        guard let samples = json?["samples"] as? [Float],
              let duration = json?["duration"] as? TimeInterval,
              let sampleRate = json?["sampleRate"] as? Double else {
            throw CacheError.waveformGenerationFailed("Invalid waveform cache data")
        }
        return CachedWaveform(samples: samples, duration: duration, sampleRate: sampleRate)
    }
}
