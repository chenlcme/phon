import Foundation

public struct BiquadCoefficients: Equatable, Sendable {
    public let b0: Double
    public let b1: Double
    public let b2: Double
    public let a1: Double
    public let a2: Double

    public static let identity = BiquadCoefficients(b0: 1, b1: 0, b2: 0, a1: 0, a2: 0)

    private init(b0: Double, b1: Double, b2: Double, a1: Double, a2: Double) {
        self.b0 = b0
        self.b1 = b1
        self.b2 = b2
        self.a1 = a1
        self.a2 = a2
    }

    func interpolated(toward target: Self, fraction: Double) -> Self {
        Self(b0: b0 + (target.b0 - b0) * fraction,
             b1: b1 + (target.b1 - b1) * fraction,
             b2: b2 + (target.b2 - b2) * fraction,
             a1: a1 + (target.a1 - a1) * fraction,
             a2: a2 + (target.a2 - a2) * fraction)
    }

    public init(filter: ParametricFilter, sampleRate: Double) {
        guard sampleRate.isFinite, sampleRate > 0, filter.frequency.isFinite, filter.frequency > 0,
              filter.gain.isFinite, filter.gain != 0,
              filter.type != .peaking || (filter.q.isFinite && filter.q > 0)
        else {
            self = .identity
            return
        }
        if filter.frequency >= sampleRate / 2 {
            // At Nyquist the peak and high shelf vanish. A low shelf
            // spans the entire band, including its upper endpoint.
            let gain = filter.type == .lowShelf ? pow(10, filter.gain / 20) : 1
            self = gain.isFinite ? Self(b0: gain, b1: 0, b2: 0, a1: 0, a2: 0) : .identity
            return
        }
        let b: (Double, Double, Double)
        let a: (Double, Double, Double)
        let omega = 2 * Double.pi * filter.frequency / sampleRate
        let cosine = cos(omega)
        let amplitude = pow(10, filter.gain / 40)
        switch filter.type {
        case .peaking:
            let alpha = sin(omega) / (2 * filter.q)
            b = (1 + alpha * amplitude, -2 * cosine, 1 - alpha * amplitude)
            a = (1 + alpha / amplitude, -2 * cosine, 1 - alpha / amplitude)
        case .lowShelf, .highShelf:
            // Web Audio uses a fixed shelf slope S = 1 and ignores Q for shelves.
            let sum = amplitude + 1
            let difference = amplitude - 1
            let shelf = sqrt(2 * amplitude) * sin(omega)
            if filter.type == .lowShelf {
                b = (amplitude * (sum - difference * cosine + shelf),
                     2 * amplitude * (difference - sum * cosine),
                     amplitude * (sum - difference * cosine - shelf))
                a = (sum + difference * cosine + shelf, -2 * (difference + sum * cosine),
                     sum + difference * cosine - shelf)
            } else {
                b = (amplitude * (sum + difference * cosine + shelf),
                     -2 * amplitude * (difference + sum * cosine),
                     amplitude * (sum + difference * cosine - shelf))
                a = (sum - difference * cosine + shelf, 2 * (difference - sum * cosine),
                     sum - difference * cosine - shelf)
            }
        }
        let normalized = Self(b0: b.0 / a.0, b1: b.1 / a.0, b2: b.2 / a.0,
                              a1: a.1 / a.0, a2: a.2 / a.0)
        self = normalized.b0.isFinite && normalized.b1.isFinite && normalized.b2.isFinite
            && normalized.a1.isFinite && normalized.a2.isFinite ? normalized : .identity
    }
}

public enum BiquadMath {
    public static func magnitudeDB(filter: ParametricFilter, at frequency: Double, sampleRate: Double = 48000) -> Double {
        Response(filter: filter, sampleRate: sampleRate).magnitudeDB(at: frequency, sampleRate: sampleRate)
    }

    public static func combinedResponseDB(
        filters: [ParametricFilter], frequencies: [Double], sampleRate: Double = 48000
    ) -> [Double] {
        let responses = filters.filter { $0.gain != 0 }.map { Response(filter: $0, sampleRate: sampleRate) }
        return frequencies.map { frequency in
            responses.reduce(0) { $0 + $1.magnitudeDB(at: frequency, sampleRate: sampleRate) }
        }
    }

    public static func logarithmicFrequencies(count: Int, minHz: Double = 20, maxHz: Double = 20000) -> [Double] {
        guard count > 0, minHz.isFinite, maxHz.isFinite, minHz > 0, maxHz >= minHz else { return [] }
        guard count > 1 else { return [minHz] }
        return (0..<count).map { index in
            if index == count - 1 { return maxHz }
            return minHz * pow(maxHz / minHz, Double(index) / Double(count - 1))
        }
    }

    private struct Response {
        let c: BiquadCoefficients

        init(filter: ParametricFilter, sampleRate: Double) {
            c = BiquadCoefficients(filter: filter, sampleRate: sampleRate)
        }

        func magnitudeDB(at frequency: Double, sampleRate: Double) -> Double {
            // Rotate the polynomial by z before taking its norm to keep the
            // real and imaginary evaluations well conditioned near DC.
            let omega = 2 * Double.pi * min(max(0, frequency), sampleRate / 2) / sampleRate
            let cosine = cos(omega)
            let sine = sin(omega)
            let numerator = hypot((c.b0 + c.b2) * cosine + c.b1, (c.b0 - c.b2) * sine)
            let denominator = hypot((1 + c.a2) * cosine + c.a1, (1 - c.a2) * sine)
            return 20 * log10(max(numerator, .leastNormalMagnitude) / max(denominator, .leastNormalMagnitude))
        }
    }
}
