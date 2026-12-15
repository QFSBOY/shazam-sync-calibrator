// Listen mode: follow a song that's playing nearby (a party, a shop, a car
// radio) using only the microphone and ShazamKit.
//
// Matching keeps running while listening, so each match corrects the clock
// and a song change is picked up within seconds. Phases (see SyncMath/ListenMath.swift):
// off → searching → following ⇄ lost. Stops by itself after
// `timers.autoStopAfter` seconds without any match (battery, privacy).
// Nothing is recorded: ShazamKit matches a signature computed on the device.
#if canImport(ShazamKit) && os(iOS)
import Combine
import Foundation
import ShazamKit
import SyncMath

@MainActor
public final class RoomListener: ObservableObject {
    public struct HeardSong: Equatable, Sendable {
        public var title: String
        public var artist: String
        public var artworkURL: URL?
        public var isrc: String?
        /// Where in the song the room was at `readAt`…
        public var positionMs: Double
        /// …which was this moment.
        public var readAt: Date

        /// Where the song is at `now`.
        public func positionMs(at now: Date = Date()) -> Double {
            ListenMath.positionMs(heardMs: positionMs, readAt: readAt.timeIntervalSinceReferenceDate,
                                  now: now.timeIntervalSinceReferenceDate)
        }
    }

    public enum StopReason: Equatable, Sendable {
        case requested
        case noMusicHeard
        case microphoneDenied
        case microphoneUnavailable
    }

    @Published public private(set) var phase: ListenPhase = .off
    @Published public private(set) var current: HeardSong?
    @Published public private(set) var lastMatch: Date?
    @Published public private(set) var lastStopReason: StopReason?

    /// Every accepted match (same song or a new one). Use `positionMs(at:)` and
    /// `ListenMath.needsCorrection` to decide whether to move your clock.
    public var onMatch: (@MainActor (HeardSong) -> Void)?
    public var onStop: (@MainActor (StopReason) -> Void)?
    /// Same meaning as on AutoCalibrator.
    public var willActivateAudio: (() -> Void)? {
        get { mic.willActivateAudio } set { mic.willActivateAudio = newValue }
    }
    public var didDeactivateAudio: (() -> Void)? {
        get { mic.didDeactivateAudio } set { mic.didDeactivateAudio = newValue }
    }

    public var timers: ListenTimers {
        get { tracker.timers } set { tracker.timers = newValue }
    }
    public var maxFrequencySkew: Double = 0.01
    public var isOn: Bool { phase != .off }

    private let mic = MicrophoneMatcher()
    private var tracker: ListenTracker
    private var watchdog: Timer?

    public init(timers: ListenTimers = .init()) {
        tracker = ListenTracker(timers: timers)
        mic.onMatch = { [weak self] in self?.matched($0) }
    }

    private static var now: Double { ProcessInfo.processInfo.systemUptime }

    public func start() async {
        guard !isOn else { return }
        lastStopReason = nil
        do {
            try await mic.start()
        } catch MicrophoneError.permissionDenied {
            lastStopReason = .microphoneDenied; return
        } catch {
            lastStopReason = .microphoneUnavailable; return
        }
        tracker.start(at: Self.now)
        lastMatch = nil
        current = nil
        phase = tracker.phase
        watchdog = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    public func stop() { stop(reason: .requested) }

    private func stop(reason: StopReason) {
        guard isOn else { return }
        watchdog?.invalidate(); watchdog = nil
        mic.stop()
        tracker.stop()
        phase = tracker.phase
        lastStopReason = reason
        onStop?(reason)
    }

    private func tick() {
        switch tracker.tick(at: Self.now) {
        case .shouldAutoStop: stop(reason: .noMusicHeard)
        case .becameLost, .unchanged: phase = tracker.phase
        }
    }

    private func matched(_ match: HeardMatch) {
        guard isOn, let title = match.title, abs(match.frequencySkew) < maxFrequencySkew else { return }
        let song = HeardSong(title: title, artist: match.artist ?? "", artworkURL: match.artworkURL, isrc: match.isrc,
                             positionMs: match.positionSeconds * 1000, readAt: match.readAt)
        tracker.matched(at: Self.now)
        phase = tracker.phase
        current = song
        lastMatch = Date()
        onMatch?(song)
    }
}
#endif
