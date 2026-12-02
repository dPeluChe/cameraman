import AVFoundation
import Foundation
import UniformTypeIdentifiers

/// Opens video and audio that macOS can't (MKV, WebM, AVI, MXF, Ogg…) by rewrapping them into a QuickTime movie
/// with ffmpeg: the streams are copied when macOS can decode them, and only what it can't is converted.
public enum MediaConverter {
    /// Extensions offered on import besides what AVFoundation reads itself.
    public static let extraExtensions = ["mkv", "webm", "avi", "flv", "wmv", "asf", "mts", "m2ts", "ts", "mxf",
                                         "ogv", "ogg", "opus", "3gp", "vob", "f4v", "dv"]

    public static var importTypes: [UTType] {
        [.movie, .video, .audio, .audiovisualContent] + extraExtensions.compactMap { UTType(filenameExtension: $0) }
    }

    /// `CAMERAMAN_FFMPEG` (checks), the app's own build (Contents/Helpers/ffmpeg), else one from Homebrew.
    /// `cameraman-mcp` lives in Contents/Helpers itself, so ffmpeg is also looked for next to the executable.
    public static var ffmpeg: URL? {
        let bundled = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/ffmpeg").path
        let sibling = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("ffmpeg").path
        let override = ProcessInfo.processInfo.environment["CAMERAMAN_FFMPEG"]
        return ([override, bundled, sibling].compactMap { $0 } + ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"])
            .first { FileManager.default.isExecutableFile(atPath: $0) }
            .map(URL.init(fileURLWithPath:))
    }

    public enum ConversionError: LocalizedError {
        case noConverter(String)
        case failed(String)

        public var errorDescription: String? {
            switch self {
            case .noConverter(let name):
                return "macOS can't open “\(name)”, and the converter for it is missing. Install ffmpeg (brew install ffmpeg) and try again."
            case .failed(let name):
                return "“\(name)” could not be converted into a format macOS plays."
            }
        }
    }

    /// Whether macOS plays the file as it is: it has a track, and its picture and sound decode.
    public static func isPlayable(_ url: URL) async -> Bool {
        let asset = AVURLAsset(url: url)
        guard let tracks = try? await asset.load(.tracks), !tracks.isEmpty else { return false }
        for type in [AVMediaType.video, .audio] {
            guard let track = tracks.first(where: { $0.mediaType == type }) else { continue }
            if !decodes(track, of: asset) { return false }
        }
        return true
    }

    /// Reads the first sample of a track through a decoder: the cheapest proof macOS can decode it.
    static func decodes(_ track: AVAssetTrack, of asset: AVAsset) -> Bool {
        guard let reader = try? AVAssetReader(asset: asset) else { return false }
        let settings: [String: Any] = track.mediaType == .video
            ? [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            : [AVFormatIDKey: kAudioFormatLinearPCM]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        guard reader.canAdd(output) else { return false }
        reader.add(output)
        guard reader.startReading() else { return false }
        defer { reader.cancelReading() }
        return output.copyNextSampleBuffer() != nil && reader.status != .failed
    }

    /// Converts `source` into a movie at `destination` (.mov) that macOS plays.
    public static func makePlayable(_ source: URL, to destination: URL) async throws {
        guard let ffmpeg else { throw ConversionError.noConverter(source.lastPathComponent) }
        let input = ["-i", source.path, "-map", "0:v:0?", "-map", "0:a:0?"]
        let attempts: [[String]] = [
            // Rewrap: instant for H.264/HEVC/AAC inside MKV and friends. HEVC needs the hvc1 tag to play.
            input + ["-c", "copy", "-tag:v", "hvc1"],
            input + ["-c", "copy"],
            // The picture copies but the sound doesn't play (Vorbis, Opus, DTS): AAC.
            input + ["-c:v", "copy", "-tag:v", "hvc1", "-c:a", "aac", "-b:a", "256k"],
            input + ["-c:v", "copy", "-c:a", "aac", "-b:a", "256k"],
            // Neither: the hardware encoder. 8-bit 4:2:0 so every Mac decodes it; a bitrate, as -q:v is Apple silicon only.
            input + ["-c:v", "h264_videotoolbox", "-b:v", "12M", "-pix_fmt", "yuv420p", "-c:a", "aac", "-b:a", "256k"]
        ]
        for arguments in attempts {
            try Task.checkCancellation()
            try? FileManager.default.removeItem(at: destination)
                let converted = await run(ffmpeg, arguments + ["-f", "mov", destination.path])
            if converted, await isPlayable(destination) { return }
        }
        try? FileManager.default.removeItem(at: destination)
        throw ConversionError.failed(source.lastPathComponent)
    }

    static func run(_ binary: URL, _ arguments: [String]) async -> Bool {
        let process = Process()
        process.executableURL = binary
        process.arguments = ["-hide_banner", "-loglevel", "error", "-nostdin", "-y"] + arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                process.terminationHandler = { continuation.resume(returning: $0.terminationStatus == 0) }
                do {
                    try Task.checkCancellation()
                    try process.run()
                } catch {
                    continuation.resume(returning: false)
                }
            }
        } onCancel: {
            // terminate() on a process that never launched raises an Objective-C exception.
            if process.isRunning { process.terminate() }
        }
    }
}

extension ProjectLibrary {
    /// `stageAsset` for video and audio: a file macOS can't play is converted into `assets/<name>.mov` instead of
    /// copied. Images and playable media are staged as they are.
    public nonisolated static func stageMedia(from sourceURL: URL, intoProjectDirectory projectDir: URL) async throws -> String {
        let isImage = UTType(filenameExtension: sourceURL.pathExtension.lowercased())?.conforms(to: .image) ?? false
        let playable = isImage ? true : await MediaConverter.isPlayable(sourceURL)
        if playable {
            return try stageAsset(from: sourceURL, intoProjectDirectory: projectDir)
        }
        let assets = projectDir.appendingPathComponent("assets", isDirectory: true)
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        var name = sourceURL.deletingPathExtension().lastPathComponent + ".mov"
        if FileManager.default.fileExists(atPath: assets.appendingPathComponent(name).path) {
            name = sourceURL.deletingPathExtension().lastPathComponent + "-\(UUID().uuidString.prefix(6)).mov"
        }
        try await MediaConverter.makePlayable(sourceURL, to: assets.appendingPathComponent(name))
        return "assets/\(name)"
    }
}
