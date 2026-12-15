// What AutoCalibrator calibrates: anything with a song title, a playback
// clock and somewhere to store an offset. Conform a type to
// `SyncCalibratable`, or build a `CalibrationTarget` from closures.
@_exported import SyncMath

@MainActor
public protocol SyncCalibratable: AnyObject {
    /// Whether something is playing right now (calibration needs audible music).
    var isPlaying: Bool { get }
    /// Title of what's playing, used to ignore matches for a different song. nil = don't check.
    var nowPlayingTitle: String? { get }
    /// Your playback clock right now, in ms. Read it fresh each call (not a value
    /// that only advances while some view is on screen).
    var playbackPositionMs: Double { get }
    /// Store the new offset (ms). Return the previous one if you have it.
    func applySyncOffset(_ offsetMs: Double) -> Double?
}

public struct CalibrationTarget {
    public var isPlaying: @MainActor () -> Bool
    public var title: @MainActor () -> String?
    public var positionMs: @MainActor () -> Double
    public var apply: @MainActor (Double) -> Double?

    public init(
        isPlaying: @escaping @MainActor () -> Bool = { true },
        title: @escaping @MainActor () -> String?,
        positionMs: @escaping @MainActor () -> Double,
        apply: @escaping @MainActor (Double) -> Double?
    ) {
        self.isPlaying = isPlaying
        self.title = title
        self.positionMs = positionMs
        self.apply = apply
    }

    @MainActor
    public init(_ player: some SyncCalibratable) {
        self.init(
            isPlaying: { [weak player] in player?.isPlaying ?? false },
            title: { [weak player] in player?.nowPlayingTitle },
            positionMs: { [weak player] in player?.playbackPositionMs ?? 0 },
            apply: { [weak player] v in player?.applySyncOffset(v) }
        )
    }
}
