import Foundation

/// Stereo-linked look-ahead peak limiter. The gain is the minimum of what each frame needs over the look-ahead,
/// eased back up by the release and then averaged over the look-ahead, so no frame comes out above the ceiling
/// and the gain never jumps. Output lags input by `delay` frames.
struct PeakLimiter {
    let ceiling: Float
    let lookahead: Int
    private let releaseCoefficient: Float

    private var pending: [(Float, Float)]
    private var gains: [Float]
    private var gainSum: Double
    private var released: Float = 1
    private var index = 0
    private var frame = 0
    /// Sliding minimum of the required gains: (frame, gain), gains increasing from the front.
    private var window: [(Int, Float)] = []
    private var windowHead = 0

    var delay: Int { lookahead - 1 }

    init(ceilingDB: Double, sampleRate: Double, lookaheadSeconds: Double = 0.005, releaseSeconds: Double = 0.08) {
        ceiling = Float(pow(10, ceilingDB / 20))
        lookahead = max(2, Int(sampleRate * lookaheadSeconds))
        releaseCoefficient = Float(1 - exp(-1 / (sampleRate * releaseSeconds)))
        pending = Array(repeating: (0, 0), count: lookahead)
        gains = Array(repeating: 1, count: lookahead)
        gainSum = Double(lookahead)
    }

    /// Processes interleaved stereo in place; the first `delay` frames ever returned are silence.
    mutating func process(_ samples: inout [Float]) {
        var i = 0
        while i + 1 < samples.count {
            let (l, r) = step(samples[i], samples[i + 1])
            samples[i] = l
            samples[i + 1] = r
            i += 2
        }
    }

    /// The last `delay` frames, pushed out with silence.
    mutating func flush() -> [Float] {
        var tail = [Float](repeating: 0, count: delay * 2)
        process(&tail)
        return tail
    }

    private mutating func step(_ l: Float, _ r: Float) -> (Float, Float) {
        let peak = max(abs(l), abs(r))
        let need: Float = peak > ceiling ? ceiling / peak : 1
        pending[index] = (l, r)
        while window.count > windowHead, window[window.count - 1].1 >= need { window.removeLast() }
        window.append((frame, need))
        if window[windowHead].0 <= frame - lookahead { windowHead += 1 }
        if windowHead > 4096 {
            window.removeFirst(windowHead)
            windowHead = 0
        }
        frame += 1
        let target = window[windowHead].1
        released = target < released ? target : released + (target - released) * releaseCoefficient
        gainSum += Double(released - gains[index])
        gains[index] = released
        index = (index + 1) % lookahead
        // `index` now points at the oldest pending frame: `delay` frames back.
        let gain = min(1, Float(gainSum / Double(lookahead)))
        let (dl, dr) = pending[index]
        return (dl * gain, dr * gain)
    }
}
