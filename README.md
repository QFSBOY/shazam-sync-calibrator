# shazam-sync-calibrator

Use ShazamKit and the microphone to measure how far your app's playback clock is from what people actually hear, and to follow a song playing nearby.

**Useful for** iOS apps that show something in time with music (lyrics, visuals, light shows) and need a sync offset for a given room or speaker, or want to run on the clock of a song they don't control. Two pieces:

- **`AutoCalibrator`**: listens for up to 20 s, collects up to 5 ShazamKit matches, and turns them into an offset: `clockNowMs − heardPositionMs`, outliers dropped, median, rounded to 10 ms, clamped to your allowed range, then handed to your `apply` closure.
- **`RoomListener`** ("listen mode"): follows a song playing nearby with `searching` / `following` / `lost` phases, re-matching continuously so a song change or drift is picked up within seconds, and stops by itself after 10 minutes with no match.

Neither records or stores audio: ShazamKit computes a signature on the device and only that is matched. Neither depends on any particular player; you supply the clock.

The maths lives in a separate **`SyncMath`** target with no Apple-only imports, so it builds and tests on Linux. The ShazamKit/AVFoundation code is behind `#if canImport(ShazamKit) && os(iOS)`.

## Requirements

- iOS 17+ (uses `AVAudioApplication.requestRecordPermission()`).
- `NSMicrophoneUsageDescription` in your Info.plist, for example: *"Listens to music playing near you to line up timing. No audio is recorded."*
- The **ShazamKit** capability (App Service) enabled for your App ID in the Apple Developer portal. Without it, matching fails (you get `.failed(.shazamError)`).
- The music must be audible to the device's microphone. Headphones can't be heard.

The audio session is set to `.playAndRecord` with `.mixWithOthers` + `.defaultToSpeaker`, mode `.default` (not `.measurement`, which lowers the device's output level), so music already playing on the phone keeps playing. If your app keeps its own audio session (for example a silent keep-alive player), pause it in `willActivateAudio` and resume it in `didDeactivateAudio`.

## Quick usage

```swift
import ShazamSync   // re-exports SyncMath

// 1. Calibrate an offset
@MainActor final class Player: SyncCalibratable {
    var isPlaying: Bool { /* … */ true }
    var nowPlayingTitle: String? { /* title, or nil to skip the same-song check */ nil }
    var playbackPositionMs: Double { /* your clock, read fresh */ 0 }
    var syncOffsetMs: Double = 0
    func applySyncOffset(_ v: Double) -> Double? { defer { syncOffsetMs = v }; return syncOffsetMs }
}

let calibrator = AutoCalibrator(config: .init(perceptualLeadMs: 300, allowedRangeMs: -500...1000))
await calibrator.start(player)          // or start(CalibrationTarget(title:positionMs:apply:))
// observe calibrator.state: .listening(heard:) → .done(offsetMs:previousMs:) | .failed(reason)
// reason.message has default plain-language text

// 2. Listen mode
let listener = RoomListener()
listener.onMatch = { song in
    let now = song.positionMs()                          // advanced to "now"
    if ListenMath.needsCorrection(currentMs: myClockMs, heardMs: now) { myClockMs = now }
}
listener.onStop = { reason in /* .requested, .noMusicHeard, .microphoneDenied, … */ }
await listener.start()
// observe listener.phase: .searching → .following ⇄ .lost → .off
```

You can also copy the files in `Sources/` straight into an app target (drop the `import SyncMath` lines when everything is in one module).

## How the offset is measured

`SHMatchedMediaItem.predictedCurrentMatchOffset` is the position in the song *now* (it already accounts for the time spent matching), so it can be compared directly with your clock read at the same moment.

| What limits precision | Handling |
|---|---|
| Mic path and room acoustics add a little delay | Accepted: the listener hears that delay too |
| Sped-up / slowed versions drift (`frequencySkew`) | Matches with \|skew\| ≥ 0.01 are skipped |
| Shazam matches a different version (live, longer intro) | Only matches whose title looks like the playing song count; samples > 400 ms from the median are dropped |
| Repeated choruses lock onto the wrong repeat | Same outlier filter; several matches, median |
| A broken clock (e.g. one that only advances while a view is visible) | Results far outside the allowed range fail as `.badMeasurement` instead of being clamped and saved |

Physically exact sync often feels slightly late when reading along. `perceptualLeadMs` (default 0) is subtracted from every result; a few hundred ms makes words light just before they're heard. Tune it by ear on a few songs, using `lastSamples` for the raw values.

## Tests

```sh
swift test          # runs SyncMathTests (macOS or Linux)
```

The ShazamKit classes need a real device with a microphone and aren't unit-tested.

---

Pulled out of a larger personal project and generalised as a starting point; expect to adapt it.
