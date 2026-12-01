import AVFoundation
import Foundation

/// Integrated loudness (ITU-R BS.1770-4, in LUFS) and peaks of a stereo stream.
public struct LoudnessMeasurement: Equatable, Sendable {
    public let integratedLUFS: Double
    public let samplePeakDB: Double
    /// Peak including the points between samples, 4x oversampled (dBTP).
    public let truePeakDB: Double
}

/// Accumulates interleaved stereo float frames and reports their loudness.
struct LoudnessMeter {
    private struct Biquad {
        let b0, b1, b2, a1, a2: Double
        var z1 = 0.0, z2 = 0.0

        mutating func run(_ x: Double) -> Double {
            let y = b0 * x + z1
            z1 = b1 * x - a1 * y + z2
            z2 = b2 * x - a2 * y
            return y
        }
    }

    private var filters: [[Biquad]]
    private let hop: Int
    private var hopPower = 0.0
    private var hopCount = 0
    private var hops: [Double] = []
    private var samplePeak: Float = 0
    private var truePeak: Float = 0
    private var detector = TruePeakDetector()

    init(sampleRate: Double) {
        filters = [Self.kWeighting(sampleRate), Self.kWeighting(sampleRate)]
        hop = Int(sampleRate / 10)
    }

    /// K-weighting (a high shelf, then a high-pass) for any rate, from the BS.1770 analog prototypes.
    private static func kWeighting(_ rate: Double) -> [Biquad] {
        var k = tan(.pi * 1681.974450955533 / rate)
        let q1 = 0.7071752369554196
        let vh = pow(10, 3.999843853973347 / 20)
        let vb = pow(vh, 0.4996667741545416)
        var a0 = 1 + k / q1 + k * k
        let shelf = Biquad(b0: (vh + vb * k / q1 + k * k) / a0, b1: 2 * (k * k - vh) / a0,
                           b2: (vh - vb * k / q1 + k * k) / a0, a1: 2 * (k * k - 1) / a0, a2: (1 - k / q1 + k * k) / a0)
        k = tan(.pi * 38.13547087602444 / rate)
        let q2 = 0.5003270373238773
        a0 = 1 + k / q2 + k * k
        let highPass = Biquad(b0: 1, b1: -2, b2: 1, a1: 2 * (k * k - 1) / a0, a2: (1 - k / q2 + k * k) / a0)
        return [shelf, highPass]
    }

    mutating func add(_ samples: UnsafeBufferPointer<Float>) {
        var i = 0
        while i + 1 < samples.count {
            let l = samples[i], r = samples[i + 1]
            samplePeak = max(samplePeak, abs(l), abs(r))
            truePeak = max(truePeak, detector.push(l, r))
            let x = filters[0][1].run(filters[0][0].run(Double(l)))
            let y = filters[1][1].run(filters[1][0].run(Double(r)))
            hopPower += x * x + y * y
            hopCount += 1
            if hopCount == hop {
                hops.append(hopPower / Double(hop))
                hopPower = 0
                hopCount = 0
            }
            i += 2
        }
    }

    /// Nil when the sound is shorter than one 400 ms block or all below the -70 LUFS gate.
    mutating func finish() -> LoudnessMeasurement? {
        for _ in 0..<TruePeakDetector.latency { truePeak = max(truePeak, detector.push(0, 0)) }
        guard hops.count >= 4 else { return nil }
        // 400 ms blocks overlapping by 75%, then the absolute and relative gates.
        var blocks: [Double] = []
        for k in 0...(hops.count - 4) {
            let sum: Double = hops[k] + hops[k + 1] + hops[k + 2] + hops[k + 3]
            blocks.append(sum / 4)
        }
        func lufs(_ power: Double) -> Double { -0.691 + 10 * log10(max(power, 1e-12)) }
        let audible = blocks.filter { lufs($0) > -70 }
        guard !audible.isEmpty else { return nil }
        let relativeGate = lufs(audible.reduce(0, +) / Double(audible.count)) - 10
        let gated = audible.filter { lufs($0) > relativeGate }
        guard !gated.isEmpty else { return nil }
        func db(_ v: Float) -> Double { v > 0 ? 20 * log10(Double(v)) : -120 }
        return LoudnessMeasurement(integratedLUFS: lufs(gated.reduce(0, +) / Double(gated.count)),
                                   samplePeakDB: db(samplePeak), truePeakDB: db(max(truePeak, samplePeak)))
    }
}

/// True peak of stereo frames: each gap between samples checked at 1/4, 1/2 and 3/4 with a windowed sinc.
struct TruePeakDetector {
    static let half = 8
    /// Frames a pushed frame waits before its gap is checked.
    static let latency = half

    private static let phases: [[Float]] = [0.25, 0.5, 0.75].map { p in
        let taps = (-(half - 1)...half).map { j -> Double in
            let x = p - Double(j)
            let window = 0.5 + 0.5 * cos(.pi * x / (Double(half) + 0.5))
            return sin(.pi * x) / (.pi * x) * window
        }
        let sum = taps.reduce(0, +)
        return taps.map { Float($0 / sum) }
    }

    private var left = [Float](repeating: 0, count: 2 * half)
    private var right = [Float](repeating: 0, count: 2 * half)
    private var head = 0

    /// The peak around the frame `half` frames back.
    mutating func push(_ l: Float, _ r: Float) -> Float {
        let n = 2 * Self.half
        left[head] = l
        right[head] = r
        head = (head + 1) % n
        let center = (head + Self.half - 1) % n
        var peak = max(abs(left[center]), abs(right[center]))
        for taps in Self.phases {
            var a: Float = 0, b: Float = 0
            for j in 0..<n {
                let k = (head + j) % n
                a += taps[j] * left[k]
                b += taps[j] * right[k]
            }
            peak = max(peak, abs(a), abs(b))
        }
        return peak
    }
}
