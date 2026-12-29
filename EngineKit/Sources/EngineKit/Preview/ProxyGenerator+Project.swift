//
//  ProxyGenerator+Project.swift
//  EngineKit
//
//  Per-project proxy generation (screen and camera tracks).
//

import Foundation
import AVFoundation

extension ProxyGenerator {
    /// Generate proxies for all video tracks in a project
    /// - Parameters:
    ///   - project: Project to generate proxies for
    ///   - projectDirectory: Project's directory path
    ///   - configuration: Proxy generation configuration
    ///   - progress: Optional progress handler (0.0 to 1.0)
    /// - Returns: Dictionary of track type to ProxyResult
    /// - Throws: ProxyError if generation fails
    public func generateProjectProxies(
        for project: Project,
        projectDirectory: String,
        configuration: Configuration = .default,
        progress: ProgressHandler? = nil
    ) async throws -> [String: ProxyResult] {
        var results: [String: ProxyResult] = [String: ProxyResult]()
        let proxiesDirectory = (projectDirectory as NSString).appendingPathComponent("proxies")

        // Create proxies directory if it doesn't exist
        if !FileManager.default.fileExists(atPath: proxiesDirectory) {
            try FileManager.default.createDirectory(
                atPath: proxiesDirectory,
                withIntermediateDirectories: true,
                attributes: nil
            )
        }

        // Determine which tracks need proxies
        var tracksToProcess: [(type: String, sourcePath: String, outputPath: String)] = []

        guard let sources = project.primarySources else {
            // No sources to process
            return [:]
        }

        // Screen track
        let screenProxyPath = (proxiesDirectory as NSString).appendingPathComponent("screen_proxy.mov")
        tracksToProcess.append((
            type: "screen",
            sourcePath: (projectDirectory as NSString).appendingPathComponent(sources.screen.path),
            outputPath: screenProxyPath
        ))

        // Camera track (if present)
        if let camera = sources.camera {
            let cameraProxyPath = (proxiesDirectory as NSString).appendingPathComponent("camera_proxy.mov")
            tracksToProcess.append((
                type: "camera",
                sourcePath: (projectDirectory as NSString).appendingPathComponent(camera.path),
                outputPath: cameraProxyPath
            ))
        }

        // Generate proxies for each track
        let totalTracks = tracksToProcess.count
        for (index, track) in tracksToProcess.enumerated() {
            // Calculate progress range for this track
            let progressStart = Double(index) / Double(totalTracks)
            let progressEnd = Double(index + 1) / Double(totalTracks)

            let trackProgress: ProgressHandler = { trackProgress in
                let overallProgress = progressStart + (trackProgress * (progressEnd - progressStart))
                progress?(overallProgress)
            }

            // Check if proxy already exists and is up to date
            if FileManager.default.fileExists(atPath: track.outputPath) {
                let sourceAttributes = try FileManager.default.attributesOfItem(atPath: track.sourcePath)
                let proxyAttributes = try FileManager.default.attributesOfItem(atPath: track.outputPath)

                let sourceModDate = sourceAttributes[.modificationDate] as? Date ?? Date.distantPast
                let proxyModDate = proxyAttributes[.modificationDate] as? Date ?? Date.distantPast

                if proxyModDate > sourceModDate {
                    // Proxy is up to date, skip generation
                    let sourceSizeBytes = sourceAttributes[.size] as? UInt64 ?? 0
                    let proxySizeBytes = proxyAttributes[.size] as? UInt64 ?? 0

                    results[track.type] = ProxyResult(
                        proxyPath: track.outputPath,
                        sourcePath: track.sourcePath,
                        duration: 0, // Duration will be loaded by PreviewEngine
                        sizeBytes: proxySizeBytes,
                        originalSizeBytes: sourceSizeBytes
                    )
                    continue
                }
            }

            // Generate proxy
            let result = try await generateProxy(
                from: track.sourcePath,
                to: track.outputPath,
                configuration: configuration,
                progress: trackProgress
            )

            results[track.type] = result
        }

        return results
    }
}
