// Accelerate provides vDSP for the Fourier transform.
import Accelerate
// Foundation provides Date and DispatchQueue.
import Foundation

/// Turns blocks of audio samples into a few bar heights (MUS-07): a Hann window, a real Fourier
/// transform, then the loudest bin in each of a few frequency bands spaced evenly on a log scale
/// between 60 Hz and 10 kHz, mapped from decibels to 0…1 and smoothed so bars fall gently.
struct SpectrumAnalyzer {
    /// Samples per transform; a power of two.
    let frameCount: Int
    /// The number of bars.
    let bandCount: Int
    /// The samples' rate in hertz.
    let sampleRate: Double
    /// The transform.
    private let dft: vDSP.DiscreteFourierTransform<Float>
    /// The window, applied before the transform.
    private let window: [Float]
    /// Each band's first and last bin.
    private let bandBins: [ClosedRange<Int>]
    /// The last heights, for smoothing.
    private(set) var levels: [Float]

    /// The quietest level shown, in decibels relative to full scale.
    static let floorDecibels: Float = -60

    /// Creates an analyzer.
    /// - Parameters:
    ///   - frameCount: Samples per transform (a power of two).
    ///   - bandCount: Bars.
    ///   - sampleRate: Hertz.
    init?(frameCount: Int = 1024, bandCount: Int = 4, sampleRate: Double) {
        // A transform needs a power of two and some bars.
        guard frameCount >= 64, frameCount & (frameCount - 1) == 0, bandCount > 0, sampleRate > 0 else { return nil }
        // Real input, complex output, forward.
        guard
            let dft = try? vDSP.DiscreteFourierTransform<Float>(
                previous: nil, count: frameCount, direction: .forward, transformType: .complexReal,
                ofType: Float.self)
        else { return nil }
        // Store the sizes.
        self.frameCount = frameCount
        // Bars.
        self.bandCount = bandCount
        // Rate.
        self.sampleRate = sampleRate
        // The transform.
        self.dft = dft
        // A Hann window, so a block's edges don't smear the spectrum.
        window = vDSP.window(
            ofType: Float.self, usingSequence: .hanningDenormalized, count: frameCount, isHalfWindow: false)
        // Hertz per bin.
        let binWidth = sampleRate / Double(frameCount)
        // The highest usable bin.
        let lastBin = frameCount / 2 - 1
        // Band edges, evenly spaced on a log scale.
        let low = log10(60.0)
        // Up to 10 kHz, or what the rate allows.
        let high = log10(min(10_000, sampleRate / 2 * 0.95))
        // Each band's bins.
        bandBins = (0..<bandCount).map { band in
            // The band's lower edge.
            let from = pow(10, low + (high - low) * Double(band) / Double(bandCount))
            // Its upper edge.
            let to = pow(10, low + (high - low) * Double(band + 1) / Double(bandCount))
            // As bins, at least one wide.
            let first = min(max(1, Int(from / binWidth)), lastBin)
            // The last bin.
            let last = min(max(first, Int(to / binWidth)), lastBin)
            // The range.
            return first...last
        }
        // Silent to start.
        levels = Array(repeating: 0, count: bandCount)
    }

    /// Analyzes one block and returns the new bar heights.
    /// - Parameter samples: Exactly `frameCount` mono samples between -1 and 1.
    /// - Returns: One height per band, 0…1.
    mutating func analyze(_ samples: [Float]) -> [Float] {
        // Wrong size: keep the old heights.
        guard samples.count == frameCount else { return levels }
        // Windowed.
        let windowed = vDSP.multiply(samples, window)
        // Real input as the real part, zero imaginary.
        let imaginary = [Float](repeating: 0, count: frameCount)
        // The spectrum.
        let (real, imag) = dft.transform(real: windowed, imaginary: imaginary)
        // Each band's height.
        var target = [Float](repeating: 0, count: bandCount)
        // Band by band.
        for (band, bins) in bandBins.enumerated() {
            // The loudest bin in the band.
            var peak: Float = 0
            // Each bin.
            for bin in bins {
                // Its magnitude.
                let magnitude = (real[bin] * real[bin] + imag[bin] * imag[bin]).squareRoot()
                // Keep the largest.
                peak = max(peak, magnitude)
            }
            // A full-scale sine's peak bin is about frameCount / 4 with this window.
            let normalized = peak / (Float(frameCount) / 4)
            // In decibels.
            let decibels = 20 * log10(max(normalized, 1e-7))
            // Mapped to 0…1 above the floor.
            target[band] = min(1, max(0, (decibels - Self.floorDecibels) / -Self.floorDecibels))
        }
        // Rise at once, fall gently.
        for band in 0..<bandCount {
            // Up: follow; down: ease.
            levels[band] = target[band] > levels[band] ? target[band] : levels[band] * 0.7 + target[band] * 0.3
        }
        // The new heights.
        return levels
    }
}

/// Bar heights from the system's audio, for the views that show them (MUS-07). The feature feeds
/// it while live audio is on and something plays; bars fall back to their own rhythm when it
/// goes quiet.
@MainActor final class SpectrumFeed {
    /// The one feed the bars read.
    static let shared = SpectrumFeed()

    /// Receivers of new heights, or nil when the live feed stops.
    private var subscribers: [UUID: @MainActor ([Float]?) -> Void] = [:]
    /// The last heights, or nil while not live.
    private(set) var levels: [Float]?

    /// Adds a receiver; it's told the current heights at once.
    /// - Parameter handler: Gets each update.
    /// - Returns: A key for `unsubscribe`.
    func subscribe(_ handler: @escaping @MainActor ([Float]?) -> Void) -> UUID {
        // A new key.
        let id = UUID()
        // Keep it.
        subscribers[id] = handler
        // Tell it where things stand.
        handler(levels)
        // The key.
        return id
    }

    /// Removes a receiver.
    /// - Parameter id: Its key.
    func unsubscribe(_ id: UUID) {
        // Forget it.
        subscribers[id] = nil
    }

    /// Publishes new heights, or nil when the live feed stops.
    /// - Parameter levels: 0…1 per bar.
    func publish(_ levels: [Float]?) {
        // Keep them.
        self.levels = levels
        // Tell everyone.
        for handler in subscribers.values { handler(levels) }
    }
}
