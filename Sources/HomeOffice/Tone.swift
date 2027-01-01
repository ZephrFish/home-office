import Foundation

/// Balance and a three-band equalizer for an output.
struct Tone: Codable, Equatable {
    /// How far the bands go, in decibels.
    static let limit: Float = 12

    /// From -1, only left, to 1, only right.
    var balance: Float = 0
    /// Decibels.
    var bass: Float = 0
    var middle: Float = 0
    var treble: Float = 0

    var isFlat: Bool { self == Tone() }

    /// Lowers the level by as much as the bands raise it at most, so that they don't distort.
    var headroom: Float {
        guard bass > 0 || middle > 0 || treble > 0 else { return 1 }
        let rate = 48_000.0
        let filters = Biquad.bands(bass: bass, middle: middle, treble: treble, sampleRate: rate)
        // Ten steps per octave, from 20 Hz to 20 kHz.
        let peak = (0...100).map { step in
            let frequency = 20 * pow(2, Double(step) / 10)
            return filters.reduce(1) { $0 * $1.response(at: frequency, sampleRate: rate) }
        }.max() ?? 1
        return Float(1 / max(peak, 1))
    }
}

/// A second-order filter, with the formulas from Robert Bristow-Johnson's Audio EQ Cookbook.
struct Biquad {
    static let count = 3

    private(set) var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0

    static func bands(bass: Float, middle: Float, treble: Float, sampleRate: Double) -> [Biquad] {
        [lowShelf(120, bass, sampleRate), peak(1000, middle, sampleRate), highShelf(6000, treble, sampleRate)]
    }

    static func lowShelf(_ frequency: Double, _ decibels: Float, _ rate: Double) -> Biquad {
        shelf(frequency, decibels, rate, direction: 1)
    }

    static func highShelf(_ frequency: Double, _ decibels: Float, _ rate: Double) -> Biquad {
        shelf(frequency, decibels, rate, direction: -1)
    }

    /// The two shelves mirror each other: only the sign of the cosine and of the middle terms differs.
    private static func shelf(_ frequency: Double, _ decibels: Float, _ rate: Double, direction: Double) -> Biquad {
        let a = pow(10, Double(decibels) / 40)
        let angle = angle(frequency, rate)
        let cosine = direction * cos(angle)
        let slope = 2 * a.squareRoot() * sin(angle) / 2 * 2.0.squareRoot()
        return Biquad(
            b0: a * ((a + 1) - (a - 1) * cosine + slope),
            b1: direction * 2 * a * ((a - 1) - (a + 1) * cosine),
            b2: a * ((a + 1) - (a - 1) * cosine - slope),
            a0: (a + 1) + (a - 1) * cosine + slope,
            a1: direction * -2 * ((a - 1) + (a + 1) * cosine),
            a2: (a + 1) + (a - 1) * cosine - slope)
    }

    static func peak(_ frequency: Double, _ decibels: Float, _ rate: Double) -> Biquad {
        let a = pow(10, Double(decibels) / 40)
        let angle = angle(frequency, rate)
        let alpha = sin(angle) / (2 * 0.7)
        return Biquad(
            b0: 1 + alpha * a, b1: -2 * cos(angle), b2: 1 - alpha * a,
            a0: 1 + alpha / a, a1: -2 * cos(angle), a2: 1 - alpha / a)
    }

    /// Headsets in a call can have rates too low for the highest band.
    private static func angle(_ frequency: Double, _ rate: Double) -> Double {
        2 * .pi * min(frequency / rate, 0.45)
    }

    private init(b0: Double, b1: Double, b2: Double, a0: Double, a1: Double, a2: Double) {
        self.b0 = b0 / a0
        self.b1 = b1 / a0
        self.b2 = b2 / a0
        self.a1 = a1 / a0
        self.a2 = a2 / a0
    }

    /// How much louder a tone of this frequency becomes.
    func response(at frequency: Double, sampleRate: Double) -> Double {
        let angle = 2 * .pi * frequency / sampleRate
        func magnitude(_ c0: Double, _ c1: Double, _ c2: Double) -> Double {
            hypot(c0 + c1 * cos(angle) + c2 * cos(2 * angle), c1 * sin(angle) + c2 * sin(2 * angle))
        }
        return magnitude(b0, b1, b2) / magnitude(1, a1, a2)
    }

    struct Memory {
        private var z1 = 0.0, z2 = 0.0

        mutating func run(_ input: Double, _ filter: Biquad) -> Double {
            let output = filter.b0 * input + z1
            z1 = filter.b1 * input - filter.a1 * output + z2
            z2 = filter.b2 * input - filter.a2 * output
            return output
        }
    }
}

/// Applies level and tone to audio. Used on the realtime audio thread: no allocation or locks after `init`.
struct ToneRenderer {
    struct Target {
        var gain: Float
        var tone: Tone
    }

    /// Channels after these, which stereo and surround devices don't have, aren't filtered.
    private static let maxChannels = 16

    private let sampleRate: Double
    /// Left, right and all other channels.
    private var levels: (Float, Float, Float)
    private var bass: Float
    private var middle: Float
    private var treble: Float
    private var filters: (Biquad, Biquad, Biquad)
    private let memory: UnsafeMutablePointer<Biquad.Memory>

    init(sampleRate: Double, target: Target) {
        self.sampleRate = sampleRate
        levels = Self.levels(target)
        (bass, middle, treble) = (target.tone.bass, target.tone.middle, target.tone.treble)
        filters = Self.filters(bass, middle, treble, sampleRate)
        memory = .allocate(capacity: Self.maxChannels * Biquad.count)
        memory.initialize(repeating: Biquad.Memory(), count: Self.maxChannels * Biquad.count)
    }

    /// To be called once, when the renderer is no longer used.
    func deallocate() { memory.deallocate() }

    private static func levels(_ target: Target) -> (Float, Float, Float) {
        (target.gain * min(1, 1 - target.tone.balance), target.gain * min(1, 1 + target.tone.balance), target.gain)
    }

    private static func filters(_ bass: Float, _ middle: Float, _ treble: Float, _ rate: Double) -> (Biquad, Biquad, Biquad) {
        (.lowShelf(120, bass, rate), .peak(1000, middle, rate), .highShelf(6000, treble, rate))
    }

    /// Copies interleaved audio, gliding towards `target` so that changes don't click.
    mutating func render(
        _ from: UnsafePointer<Float>, channels inChannels: Int, bytes inBytes: Int,
        into to: UnsafeMutablePointer<Float>, channels outChannels: Int, bytes outBytes: Int, target: Target
    ) {
        guard inChannels > 0, outChannels > 0 else { return }
        let sample = MemoryLayout<Float>.size
        let frames = min(inBytes / (inChannels * sample), outBytes / (outChannels * sample))
        let isFiltering = glideBands(to: target.tone, frames: frames)
        let goal = Self.levels(target)

        for channel in 0..<outChannels {
            // A single channel has no sides.
            let side = outChannels == 1 ? 2 : min(channel, 2)
            var level = side == 0 ? levels.0 : side == 1 ? levels.1 : levels.2
            let end = side == 0 ? goal.0 : side == 1 ? goal.1 : goal.2
            let memory = isFiltering && channel < Self.maxChannels ? memory + channel * Biquad.count : nil
            let source = min(channel, inChannels - 1)
            for frame in 0..<frames {
                level += (end - level) * 0.002
                var value = from[frame * inChannels + source] * level
                if let memory {
                    let low = memory[0].run(Double(value), filters.0)
                    value = Float(memory[2].run(memory[1].run(low, filters.1), filters.2))
                }
                to[frame * outChannels + channel] = value
            }
        }
        for _ in 0..<frames {
            levels.0 += (goal.0 - levels.0) * 0.002
            levels.1 += (goal.1 - levels.1) * 0.002
            levels.2 += (goal.2 - levels.2) * 0.002
        }
    }

    /// Returns whether there is anything to filter.
    private mutating func glideBands(to tone: Tone, frames: Int) -> Bool {
        if bass != tone.bass || middle != tone.middle || treble != tone.treble {
            let step = Float(1 - exp(-Double(frames) / (0.03 * sampleRate)))
            func glide(_ value: Float, _ goal: Float) -> Float {
                abs(goal - value) < 0.05 ? goal : value + (goal - value) * step
            }
            bass = glide(bass, tone.bass)
            middle = glide(middle, tone.middle)
            treble = glide(treble, tone.treble)
            filters = Self.filters(bass, middle, treble, sampleRate)
        }
        if bass != 0 || middle != 0 || treble != 0 { return true }
        memory.update(repeating: Biquad.Memory(), count: Self.maxChannels * Biquad.count)
        return false
    }
}
