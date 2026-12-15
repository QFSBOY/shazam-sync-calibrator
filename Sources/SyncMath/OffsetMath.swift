// Pure maths for turning ShazamKit matches into a playback offset.
//
// ShazamKit's `SHMatchedMediaItem.predictedCurrentMatchOffset` is where the
// audio in the room is *now* (already advanced past the time spent matching).
// If your app shows lyrics (or anything time-synced) at `clock − offset`, the
// offset that lines your clock up with what people hear is:
//
//     offset = yourClockNowMs − heardPositionMs
//
// One match scatters by a couple of hundred ms, so take several, drop
// outliers, use the median, round, and clamp to the range your app allows.

/// Tunables for one calibration run.
public struct CalibrationConfig: Equatable, Sendable {
    /// Stop early once this many matches have been collected.
    public var wantMatches: Int
    /// Give up listening after this many seconds.
    public var listenSeconds: Double
    /// Matches whose |frequencySkew| is at or above this are skipped: a sped-up
    /// or slowed version (radio edit, nightcore) drifts, so its position can't be trusted.
    public var maxFrequencySkew: Double
    /// Samples further than this from the rough median are dropped (a repeated
    /// chorus matched to the wrong repeat, a different intro length in the reference).
    public var outlierWindowMs: Double
    /// The result is rounded to a multiple of this.
    public var roundingMs: Double
    /// Subtracted from the measured offset. Physically exact sync often feels
    /// late when reading along; a small lead (a few hundred ms) lights words just
    /// before they're heard. 0 = physically exact.
    public var perceptualLeadMs: Double
    /// The offsets your app accepts; the result is clamped into this range.
    public var allowedRangeMs: ClosedRange<Double>
    /// A result further than this outside `allowedRangeMs` is treated as a bad
    /// measurement (not clamped and saved), because it usually means the clock
    /// being calibrated is wrong, not the sync.
    public var rejectMarginMs: Double

    public init(
        wantMatches: Int = 5,
        listenSeconds: Double = 20,
        maxFrequencySkew: Double = 0.01,
        outlierWindowMs: Double = 400,
        roundingMs: Double = 10,
        perceptualLeadMs: Double = 0,
        allowedRangeMs: ClosedRange<Double> = -1000...1000,
        rejectMarginMs: Double = 150
    ) {
        self.wantMatches = wantMatches
        self.listenSeconds = listenSeconds
        self.maxFrequencySkew = maxFrequencySkew
        self.outlierWindowMs = outlierWindowMs
        self.roundingMs = roundingMs
        self.perceptualLeadMs = perceptualLeadMs
        self.allowedRangeMs = allowedRangeMs
        self.rejectMarginMs = rejectMarginMs
    }
}

/// The result of `OffsetMath.estimate`.
public enum CalibrationOutcome: Equatable, Sendable {
    /// The offset to apply (ms), rounded and clamped.
    case offset(Double)
    /// No usable samples.
    case noSamples
    /// The measurement landed well outside the allowed range (the rounded value is attached).
    case outOfRange(measuredMs: Double)
}

public enum OffsetMath {
    /// One sample: your clock now (ms) minus where Shazam says the room is (seconds).
    public static func sample(clockMs: Double, heardPositionSeconds: Double) -> Double {
        clockMs - heardPositionSeconds * 1000
    }

    /// Whether a match is steady enough to use (see `CalibrationConfig.maxFrequencySkew`).
    public static func isReliable(frequencySkew: Double, config: CalibrationConfig = .init()) -> Bool {
        abs(frequencySkew) < config.maxFrequencySkew
    }

    /// Loose title comparison: does the song Shazam heard look like the one playing?
    /// Case-insensitive, and either may contain the other ("Song" vs "Song (Remastered)").
    /// Unknown titles on either side are accepted.
    public static func titlesMatch(heard: String?, playing: String?) -> Bool {
        guard let h = heard?.lowercased(), let p = playing?.lowercased(), !h.isEmpty, !p.isEmpty else { return true }
        return p.hasPrefix(h) || h.hasPrefix(p) || p.contains(h) || h.contains(p)
    }

    /// Median; the mean of the middle two for an even count. nil when empty.
    public static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let s = values.sorted()
        let mid = s.count / 2
        return s.count % 2 == 1 ? s[mid] : (s[mid - 1] + s[mid]) / 2
    }

    /// Keep samples within `windowMs` of the rough (upper) median. If that would
    /// drop everything, the samples are returned unchanged.
    public static func withoutOutliers(_ samples: [Double], windowMs: Double) -> [Double] {
        guard !samples.isEmpty else { return [] }
        let rough = samples.sorted()[samples.count / 2]
        let kept = samples.filter { abs($0 - rough) <= windowMs }
        return kept.isEmpty ? samples : kept
    }

    /// Rounds `value` to the nearest multiple of `step` (step <= 0 leaves it as is).
    public static func round(_ value: Double, toMultipleOf step: Double) -> Double {
        guard step > 0 else { return value }
        return (value / step).rounded() * step
    }

    /// Samples (ms, from `sample`) → the offset to apply.
    public static func estimate(samples: [Double], config: CalibrationConfig = .init()) -> CalibrationOutcome {
        let kept = withoutOutliers(samples, windowMs: config.outlierWindowMs)
        guard let med = median(kept) else { return .noSamples }
        let rounded = round(med - config.perceptualLeadMs, toMultipleOf: config.roundingMs)
        let range = config.allowedRangeMs
        guard rounded >= range.lowerBound - config.rejectMarginMs,
              rounded <= range.upperBound + config.rejectMarginMs else {
            return .outOfRange(measuredMs: rounded)
        }
        return .offset(min(max(rounded, range.lowerBound), range.upperBound))
    }
}
