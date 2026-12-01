import AVFoundation
import AudioToolbox
import Foundation

/// The mic track with everything but the voice taken out, by Apple's voice isolation (`AUSoundIsolation`). Made
/// once per source file into the project's cache and read instead of the original while the project asks for it;
/// the source is never touched.
public enum VoiceIsolation {
    /// Bumped when the recipe changes, so older renders are made again.
    static let version = 1
    static let sampleRate = 48_000.0

    /// The clean copy of `sourcePath` (relative to the project folder), also relative.
    public static func cleanPath(for sourcePath: String) -> String {
        let name = (sourcePath as NSString).lastPathComponent
        let base = (name as NSString).deletingPathExtension
        return "cache/voice/\(base)-isolated-v\(version).m4a"
    }

    /// The path the composition should read for the mic: the clean copy when asked for and made, else the source.
    public static func micPath(for project: Project, in directory: URL) -> String? {
        guard let source = project.primarySources?.audio?.mic?.path else { return nil }
        guard project.micVoiceIsolation else { return source }
        let clean = cleanPath(for: source)
        return FileManager.default.fileExists(atPath: directory.appendingPathComponent(clean).path) ? clean : source
    }

    /// Makes the clean copy of the project's mic if it is not there yet. Returns its relative path.
    @discardableResult
    public static func prepare(for project: Project, in directory: URL,
                               progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> String {
        guard let source = project.primarySources?.audio?.mic?.path else {
            throw EngineKitError.invalidConfiguration("This project has no microphone track")
        }
        let clean = cleanPath(for: source)
        let destination = directory.appendingPathComponent(clean)
        if FileManager.default.fileExists(atPath: destination.path) { return clean }
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        // The editor's button and MCP can ask at once: the second waits for the first render.
        let job = InFlight.shared.task(for: destination.path) {
            try await render(directory.appendingPathComponent(source), to: destination, progress: progress)
        }
        try await job.value
        return clean
    }

    private final class InFlight: @unchecked Sendable {
        static let shared = InFlight()
        private let lock = NSLock()
        private var tasks: [String: Task<Void, Error>] = [:]

        func task(for key: String, _ work: @escaping @Sendable () async throws -> Void) -> Task<Void, Error> {
            lock.lock()
            defer { lock.unlock() }
            if let running = tasks[key] { return running }
            let task = Task {
                defer { self.finish(key) }
                try await work()
            }
            tasks[key] = task
            return task
        }

        private func finish(_ key: String) {
            lock.lock()
            tasks[key] = nil
            lock.unlock()
        }
    }

    /// Renders `source` through voice isolation into an AAC file at `destination`, in time with the source.
    public static func render(_ source: URL, to destination: URL,
                              progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("cameraman-voice-\(UUID().uuidString).caf")
        // Written beside the destination and moved in when complete: a half-written file would pass for a finished one.
        let partial = destination.deletingLastPathComponent().appendingPathComponent(".partial-\(UUID().uuidString).m4a")
        defer {
            try? FileManager.default.removeItem(at: scratch)
            try? FileManager.default.removeItem(at: partial)
        }
        try await Task.detached(priority: .utility) {
            let frames = try isolate(source, into: scratch) { progress(0.85 * $0) }
            try Task.checkCancellation()
            let lag = try measureLag(original: source, processed: scratch)
            try write(scratch, skipping: lag, frames: frames, to: partial)
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: partial, to: destination)
            progress(1)
        }.value
    }

    // MARK: - Steps

    static func isolationUnit() -> AVAudioUnitEffect {
        let unit = AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(
            componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_AUSoundIsolation,
            componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0))
        AudioUnitSetParameter(unit.audioUnit, AudioUnitParameterID(kAUSoundIsolationParam_WetDryMixPercent),
                              kAudioUnitScope_Global, 0, 100, 0)
        return unit
    }

    /// Plays the source through the unit offline into `scratch` (float, the unit's delay included).
    /// Returns the source's length in frames at 48 kHz.
    static func isolate(_ source: URL, into scratch: URL, progress: (Double) -> Void) throws -> AVAudioFramePosition {
        let input = try AVAudioFile(forReading: source)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1) else {
            throw EngineKitError.invalidConfiguration("Audio format")
        }
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let unit = isolationUnit()
        engine.attach(player)
        engine.attach(unit)
        engine.connect(player, to: unit, format: input.processingFormat)
        engine.connect(unit, to: engine.mainMixerNode, format: format)
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4_096)
        try engine.start()
        defer { engine.stop() }
        player.scheduleFile(input, at: nil)
        player.play()

        let total = AVAudioFramePosition(Double(input.length) * sampleRate / input.processingFormat.sampleRate)
        // The unit's delay plus room for what it holds back; trimmed again by `write`.
        let tail = AVAudioFramePosition(sampleRate * 0.5)
        let output = try AVAudioFile(forWriting: scratch, settings: format.settings,
                                     commonFormat: .pcmFormatFloat32, interleaved: false)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 4_096) else {
            throw EngineKitError.invalidConfiguration("Audio buffer")
        }
        var rendered: AVAudioFramePosition = 0
        while rendered < total + tail {
            try Task.checkCancellation()
            let count = AVAudioFrameCount(min(AVAudioFramePosition(buffer.frameCapacity), total + tail - rendered))
            switch try engine.renderOffline(count, to: buffer) {
            case .success:
                try output.write(from: buffer)
                rendered += AVAudioFramePosition(buffer.frameLength)
            case .insufficientDataFromInputNode, .cannotDoInCurrentContext:
                continue
            case .error:
                throw EngineKitError.invalidConfiguration("Voice isolation stopped")
            @unknown default:
                throw EngineKitError.invalidConfiguration("Voice isolation stopped")
            }
            progress(Double(rendered) / Double(total + tail))
        }
        return total
    }

    /// How many frames the processed sound runs behind the original. The unit reports its delay, but the real one
    /// differs, so it is measured: loudness envelopes (1 ms steps) of both are lined up over the first 30 seconds.
    static func measureLag(original: URL, processed: URL) throws -> AVAudioFramePosition {
        let step = Int(sampleRate / 1_000)
        let a = try envelope(original, step: step, seconds: 30)
        let b = try envelope(processed, step: step, seconds: 30.5)
        guard a.count > 1_000 else { return 0 }
        var best = 0, bestScore = -Double.infinity
        for lag in 0...min(300, b.count - 1) {
            let n = min(a.count, b.count - lag)
            var score = 0.0
            for i in 0..<n { score += a[i] * b[i + lag] }
            if score > bestScore { bestScore = score; best = lag }
        }
        // Silence or flat noise lines up anywhere; without a clear match, shifting would only add an error.
        let energy = (a.reduce(0) { $0 + $1 * $1 } * b.reduce(0) { $0 + $1 * $1 }).squareRoot()
        guard energy > 0, bestScore / energy > 0.3 else { return 0 }
        return AVAudioFramePosition(best * step)
    }

    /// Mean absolute level per `step` frames, mean removed.
    static func envelope(_ url: URL, step: Int, seconds: Double) throws -> [Double] {
        let file = try AVAudioFile(forReading: url)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
              let converter = AVAudioConverter(from: file.processingFormat, to: format) else { return [] }
        let wanted = AVAudioFrameCount(seconds * sampleRate)
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: wanted),
              let chunk = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 8_192) else { return [] }
        var error: NSError?
        var done = false
        converter.convert(to: out, error: &error) { _, status in
            if done { status.pointee = .endOfStream; return nil }
            chunk.frameLength = 0
            do { try file.read(into: chunk) } catch { done = true }
            if chunk.frameLength == 0 { done = true; status.pointee = .endOfStream; return nil }
            status.pointee = .haveData
            return chunk
        }
        if let error { throw error }
        guard let samples = out.floatChannelData?[0] else { return [] }
        let bins = Int(out.frameLength) / step
        var levels = [Double](repeating: 0, count: bins)
        for bin in 0..<bins {
            var sum: Float = 0
            for i in 0..<step { sum += abs(samples[bin * step + i]) }
            levels[bin] = Double(sum) / Double(step)
        }
        let mean = levels.reduce(0, +) / Double(max(1, levels.count))
        return levels.map { $0 - mean }
    }

    /// Copies `frames` frames of the processed sound, starting `lag` in, to an AAC file.
    static func write(_ scratch: URL, skipping lag: AVAudioFramePosition, frames: AVAudioFramePosition, to destination: URL) throws {
        let input = try AVAudioFile(forReading: scratch)
        input.framePosition = min(lag, input.length)
        try? FileManager.default.removeItem(at: destination)
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sampleRate,
                                       AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 128_000]
        let output = try AVAudioFile(forWriting: destination, settings: settings,
                                     commonFormat: .pcmFormatFloat32, interleaved: false)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: 8_192) else { return }
        var written: AVAudioFramePosition = 0
        while written < frames {
            try Task.checkCancellation()
            buffer.frameLength = 0
            let want = AVAudioFrameCount(min(8_192, frames - written))
            if input.framePosition < input.length {
                try input.read(into: buffer, frameCount: want)
            }
            if buffer.frameLength == 0 {
                // Past the end of the render: silence to the source's length.
                buffer.frameLength = want
                if let data = buffer.floatChannelData { memset(data[0], 0, Int(want) * MemoryLayout<Float>.size) }
            }
            try output.write(from: buffer)
            written += AVAudioFramePosition(buffer.frameLength)
        }
    }
}
