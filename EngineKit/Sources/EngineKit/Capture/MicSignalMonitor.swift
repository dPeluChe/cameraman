import AVFoundation
import os

/// Tells a dead input (virtual device, muted interface) from a quiet room: real microphones always carry some noise.
final class MicSignalMonitor: Sendable {
    private struct State {
        var lastSound: Date
        var heardSound = false
    }

    /// About −100 dBFS.
    static let threshold: Float = 1e-5
    static let limitBeforeFirstSound: TimeInterval = 4
    /// Longer once it has worked: inputs with noise removal send pure silence between sentences.
    static let limitAfterSound: TimeInterval = 30

    private let state: OSAllocatedUnfairLock<State>

    init(startedAt date: Date = Date()) {
        state = OSAllocatedUnfairLock(initialState: State(lastSound: date))
    }

    /// Restarts the wait, for a resume after a pause.
    func restart(at date: Date = Date()) {
        state.withLock { $0.lastSound = date }
    }

    func observe(_ buffer: AVAudioPCMBuffer, at date: Date = Date()) {
        guard Self.hasSound(buffer) else { return }
        state.withLock {
            $0.lastSound = date
            $0.heardSound = true
        }
    }

    func isSilent(at date: Date = Date()) -> Bool {
        state.withLock {
            date.timeIntervalSince($0.lastSound) > ($0.heardSound ? Self.limitAfterSound : Self.limitBeforeFirstSound)
        }
    }

    private static func hasSound(_ buffer: AVAudioPCMBuffer) -> Bool {
        guard let channels = buffer.floatChannelData else { return true }
        let interleaved = buffer.format.isInterleaved
        let count = Int(buffer.frameLength) * (interleaved ? Int(buffer.format.channelCount) : 1)
        for channel in 0..<(interleaved ? 1 : Int(buffer.format.channelCount)) {
            for index in 0..<count where abs(channels[channel][index]) > threshold { return true }
        }
        return false
    }
}
