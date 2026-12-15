// Auto-calibrate a playback offset by listening: ShazamKit hears the song and
// says exactly where in it the room is. Compared against your own playback
// clock, that gives the offset (see SyncMath/OffsetMath.swift):
//
//     offset = clockNowMs − heardPositionMs
//
// Up to `wantMatches` matches (or `listenSeconds`), outliers dropped, median,
// rounded, clamped, then handed to the target's `apply`.
//
// Needs microphone permission, the music audible to the device's mic (a
// speaker; headphones can't be heard), and the ShazamKit capability on your App ID.
#if canImport(ShazamKit) && os(iOS)
import Combine
import Foundation
import ShazamKit
import SyncMath

@MainActor
public final class AutoCalibrator: ObservableObject {
    public enum Failure: Equatable, Sendable {
        case nothingPlaying
        case microphoneDenied
        case microphoneUnavailable
        /// No match at all (too quiet, headphones, nothing playing nearby).
        case didNotHear
        /// Matches came in, but only for a different song than the one playing.
        case differentSong
        /// ShazamKit reported an error (often: the ShazamKit capability isn't enabled for the App ID).
        case shazamError(code: Int)
        /// The result was far outside the allowed range: the clock is probably wrong.
        case badMeasurement(measuredMs: Double)

        /// Plain-language default text; replace with your own copy if you like.
        public var message: String {
            switch self {
            case .nothingPlaying: return "Play a song first, then calibrate."
            case .microphoneDenied: return "Microphone access is off. Turn it on in Settings to calibrate."
            case .microphoneUnavailable: return "Couldn't use the microphone. Try again in a moment."
            case .didNotHear: return "Couldn't hear the song. Turn it up and hold the phone near the speaker. This doesn't work with headphones."
            case .differentSong: return "That sounded like a different song. Try again while this one plays out loud."
            case .shazamError: return "Couldn't listen right now. Try again in a moment."
            case .badMeasurement: return "That didn't measure cleanly. Try again with the song playing out loud."
            }
        }
    }

    public enum State: Equatable {
        case idle
        case listening(heard: Int)
        case done(offsetMs: Double, previousMs: Double?)
        case failed(Failure)
    }

    @Published public private(set) var state: State = .idle
    public var config: CalibrationConfig
    /// Raw samples (ms) from the last run, for logging or tuning `perceptualLeadMs`.
    public private(set) var lastSamples: [Double] = []

    /// Called before the audio session switches to record and after it is released,
    /// e.g. to pause a keep-alive player that would change the session category.
    public var willActivateAudio: (() -> Void)? {
        get { mic.willActivateAudio } set { mic.willActivateAudio = newValue }
    }
    public var didDeactivateAudio: (() -> Void)? {
        get { mic.didDeactivateAudio } set { mic.didDeactivateAudio = newValue }
    }

    private let mic = MicrophoneMatcher()
    private var target: CalibrationTarget?
    private var samples: [Double] = []
    private var mismatches = 0
    private var lastError: Error?
    private var timer: Task<Void, Never>?

    public var isListening: Bool { if case .listening = state { return true } else { return false } }

    public init(config: CalibrationConfig = .init()) {
        self.config = config
        mic.onMatch = { [weak self] in self?.record($0) }
        mic.onError = { [weak self] in self?.lastError = $0 }
    }

    public func start(_ player: some SyncCalibratable) async {
        await start(CalibrationTarget(player))
    }

    public func start(_ target: CalibrationTarget) async {
        guard !isListening else { return }
        guard target.isPlaying() else { state = .failed(.nothingPlaying); return }
        self.target = target
        samples = []; mismatches = 0; lastError = nil
        state = .listening(heard: 0)
        do {
            try await mic.start()
        } catch MicrophoneError.permissionDenied {
            state = .failed(.microphoneDenied); return
        } catch {
            state = .failed(.microphoneUnavailable); return
        }
        let seconds = config.listenSeconds
        timer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.finish()
        }
    }

    public func cancel() {
        timer?.cancel()
        mic.stop()
        state = .idle
    }

    private func record(_ match: HeardMatch) {
        guard isListening, let target else { return }
        guard OffsetMath.isReliable(frequencySkew: match.frequencySkew, config: config) else { return }
        // Only trust a match for the song that's playing (Shazam can hear the whole room).
        guard OffsetMath.titlesMatch(heard: match.title, playing: target.title()) else {
            mismatches += 1
            return
        }
        // The position was read at `readAt`; advance it to now so it lines up with the clock read now.
        let heardMs = ListenMath.positionMs(heardMs: match.positionSeconds * 1000,
                                            readAt: match.readAt.timeIntervalSinceReferenceDate,
                                            now: Date().timeIntervalSinceReferenceDate)
        samples.append(target.positionMs() - heardMs)
        state = .listening(heard: samples.count)
        if samples.count >= config.wantMatches { finish() }
    }

    private func finish() {
        guard isListening else { return }
        timer?.cancel()
        mic.stop()
        lastSamples = samples
        guard let target else { state = .failed(.didNotHear); return }
        switch OffsetMath.estimate(samples: samples, config: config) {
        case .offset(let value):
            let previous = target.apply(value)
            state = .done(offsetMs: value, previousMs: previous)
        case .outOfRange(let measured):
            state = .failed(.badMeasurement(measuredMs: measured))
        case .noSamples:
            if mismatches > 0 { state = .failed(.differentSong) }
            else if let e = lastError as NSError? { state = .failed(.shazamError(code: e.code)) }
            else { state = .failed(.didNotHear) }
        }
    }
}
#endif
