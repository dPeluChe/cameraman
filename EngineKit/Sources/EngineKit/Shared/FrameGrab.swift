import AVFoundation
import Foundation

/// Frame reads that give up. `AVAssetImageGenerator` can hang inside CoreMedia on some files and never call back
/// (Editroom hit it too); without a deadline a stuck thumbnail stalls whoever awaits it, the preview actor included.
public enum FrameGrab {
    public struct TimedOut: LocalizedError {
        public let seconds: Double
        public var errorDescription: String? { "Reading a video frame took longer than \(seconds) s" }
    }

    /// The frame at `time`, or `TimedOut` after `seconds`; a late frame is dropped and the generator cancelled.
    public static func image(_ generator: AVAssetImageGenerator, at time: CMTime, timeout seconds: Double = 5) async throws -> CGImage {
        nonisolated(unsafe) let generator = generator
        return try await deadline(seconds, onTimeout: { generator.cancelAllCGImageGeneration() }) { finish in
            generator.generateCGImageAsynchronously(for: time) { image, _, error in
                if let image {
                    finish(.success(image))
                } else {
                    finish(.failure(error ?? AVError(.unknown)))
                }
            }
        }
    }

    /// Runs `start`, which reports once through `finish`. The first of that report, the deadline or the caller's
    /// cancellation wins; the timer is cancelled as soon as one does, so it doesn't hold the generator for seconds.
    static func deadline<T>(_ seconds: Double, onTimeout: @escaping @Sendable () -> Void,
                            start: (@escaping @Sendable (Result<T, Error>) -> Void) -> Void) async throws -> T {
        let gate = Gate<T>()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let timer = DispatchWorkItem {
                    if gate.resume(with: .failure(TimedOut(seconds: seconds))) { onTimeout() }
                }
                gate.set(continuation, timer: timer)
                if Task.isCancelled {
                    if gate.resume(with: .failure(CancellationError())) { onTimeout() }
                    return
                }
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + seconds, execute: timer)
                start { gate.resume(with: $0) }
            }
        } onCancel: {
            if gate.resume(with: .failure(CancellationError())) { onTimeout() }
        }
    }

    /// Resumes the continuation once; later reports are dropped.
    private final class Gate<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<T, Error>?
        private var timer: DispatchWorkItem?

        func set(_ continuation: CheckedContinuation<T, Error>, timer: DispatchWorkItem) {
            lock.lock(); defer { lock.unlock() }
            self.continuation = continuation
            self.timer = timer
        }

        @discardableResult
        func resume(with result: Result<T, Error>) -> Bool {
            lock.lock()
            let pending = continuation
            let timer = self.timer
            continuation = nil
            self.timer = nil
            lock.unlock()
            timer?.cancel()
            pending?.resume(with: result)
            return pending != nil
        }
    }
}
