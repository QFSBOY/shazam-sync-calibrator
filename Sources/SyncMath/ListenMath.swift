// Pure state for "listen mode": follow a song playing nearby.
//
//   off        not listening
//   searching  listening, nothing matched yet
//   following  a song is matched; run on its clock
//   lost       no match for `lostAfter` seconds (quiet bridge, talking): keep time, keep trying
//
// Listening stops by itself after `autoStopAfter` seconds without any match.
// Times here are plain seconds on any monotonic clock you choose
// (for example `ProcessInfo.processInfo.systemUptime`).

public enum ListenPhase: Equatable, Sendable {
    case off, searching, following, lost
}

public struct ListenTimers: Equatable, Sendable {
    public var lostAfter: Double
    public var autoStopAfter: Double
    public init(lostAfter: Double = 40, autoStopAfter: Double = 10 * 60) {
        self.lostAfter = lostAfter
        self.autoStopAfter = autoStopAfter
    }
}

public struct ListenTracker: Equatable, Sendable {
    public enum TickResult: Equatable, Sendable { case unchanged, becameLost, shouldAutoStop }

    public private(set) var phase: ListenPhase = .off
    public private(set) var startedAt: Double?
    public private(set) var lastMatchAt: Double?
    public var timers: ListenTimers

    public init(timers: ListenTimers = .init()) { self.timers = timers }

    public var isOn: Bool { phase != .off }

    public mutating func start(at now: Double) {
        phase = .searching
        startedAt = now
        lastMatchAt = nil
    }

    public mutating func matched(at now: Double) {
        guard isOn else { return }
        lastMatchAt = now
        phase = .following
    }

    public mutating func stop() {
        phase = .off
    }

    /// Seconds since the last match (or since starting, if nothing matched yet).
    public func silence(at now: Double) -> Double {
        guard let since = lastMatchAt ?? startedAt else { return 0 }
        return max(0, now - since)
    }

    /// Call periodically (every few seconds). Moves following → lost, and says
    /// when to auto-stop. Does not stop by itself: the caller tears down audio.
    public mutating func tick(at now: Double) -> TickResult {
        guard isOn else { return .unchanged }
        let quiet = silence(at: now)
        if quiet > timers.autoStopAfter { return .shouldAutoStop }
        if phase == .following, quiet > timers.lostAfter {
            phase = .lost
            return .becameLost
        }
        return .unchanged
    }
}

public enum ListenMath {
    /// Where a heard song is at `now`, given the position read at `readAt` (both seconds).
    public static func positionMs(heardMs: Double, readAt: Double, now: Double) -> Double {
        heardMs + max(0, now - readAt) * 1000
    }

    /// Whether a new match should move the running clock. Single matches scatter
    /// by about 150 ms, so ignore differences under `toleranceMs`.
    public static func needsCorrection(currentMs: Double, heardMs: Double, toleranceMs: Double = 250) -> Bool {
        abs(currentMs - heardMs) > toleranceMs
    }
}
