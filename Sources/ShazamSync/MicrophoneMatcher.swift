// Shared plumbing: microphone → ShazamKit streaming matches.
//
// ShazamKit turns the audio into a signature on the device and only the
// signature is matched. No audio is recorded or stored.
#if canImport(ShazamKit) && os(iOS)
import AVFoundation
import ShazamKit
import SyncMath

/// One ShazamKit match, reduced to plain values.
public struct HeardMatch: Equatable, Sendable {
    public var title: String?
    public var artist: String?
    public var artworkURL: URL?
    public var isrc: String?
    /// `predictedCurrentMatchOffset`: where in the song the room is, at `readAt` (seconds).
    public var positionSeconds: Double
    public var frequencySkew: Double
    public var readAt: Date

    public init(title: String?, artist: String?, artworkURL: URL?, isrc: String?,
                positionSeconds: Double, frequencySkew: Double, readAt: Date) {
        self.title = title
        self.artist = artist
        self.artworkURL = artworkURL
        self.isrc = isrc
        self.positionSeconds = positionSeconds
        self.frequencySkew = frequencySkew
        self.readAt = readAt
    }
}

public enum MicrophoneError: Error, Equatable {
    case permissionDenied
    case unavailable
}

@MainActor
final class MicrophoneMatcher: NSObject {
    var onMatch: (@MainActor (HeardMatch) -> Void)?
    var onError: (@MainActor (Error) -> Void)?
    /// Called just before the audio session switches to record, and after it is released.
    var willActivateAudio: (() -> Void)?
    var didDeactivateAudio: (() -> Void)?

    private let engine = AVAudioEngine()
    private var session: SHSession?
    private var interruptionObserver: NSObjectProtocol?
    private(set) var isRunning = false

    func start() async throws {
        guard !isRunning else { return }
        guard await AVAudioApplication.requestRecordPermission() else { throw MicrophoneError.permissionDenied }
        willActivateAudio?()
        do {
            let s = AVAudioSession.sharedInstance()
            // Mix with other audio so the music on this phone keeps playing, on the
            // speaker. Mode .default, not .measurement: measurement mode lowers the
            // device's output level while the mic is on.
            try s.setCategory(.playAndRecord, mode: .default,
                              options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP])
            try s.setActive(true)
            let session = SHSession()
            session.delegate = self
            self.session = session
            let input = engine.inputNode
            input.installTap(onBus: 0, bufferSize: 4096, format: input.outputFormat(forBus: 0)) { [weak session] buffer, when in
                session?.matchStreamingBuffer(buffer, at: when)
            }
            try engine.start()
        } catch {
            teardown()
            throw MicrophoneError.unavailable
        }
        isRunning = true
        // A call, Siri or another app can interrupt the mic; pick up again after.
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .ended else { return }
            Task { @MainActor in
                guard let self, self.isRunning else { return }
                try? AVAudioSession.sharedInstance().setActive(true)
                if !self.engine.isRunning { try? self.engine.start() }
            }
        }
    }

    func stop() {
        guard isRunning else { return }
        teardown()
    }

    private func teardown() {
        isRunning = false
        if let o = interruptionObserver { NotificationCenter.default.removeObserver(o); interruptionObserver = nil }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        session = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        didDeactivateAudio?()
    }
}

extension MicrophoneMatcher: SHSessionDelegate {
    nonisolated func session(_ session: SHSession, didFind match: SHMatch) {
        guard let item = match.mediaItems.first else { return }
        let heard = HeardMatch(title: item.title, artist: item.artist, artworkURL: item.artworkURL, isrc: item.isrc,
                               positionSeconds: item.predictedCurrentMatchOffset,
                               frequencySkew: Double(item.frequencySkew), readAt: Date())
        Task { @MainActor in self.onMatch?(heard) }
    }

    nonisolated func session(_ session: SHSession, didNotFindMatchFor signature: SHSignature, error: Error?) {
        guard let error else { return }
        Task { @MainActor in self.onError?(error) }
    }
}
#endif
