import Foundation
import AVFoundation
import MediaPlayer

/// Receives the glasses' touchpad gestures. They arrive as standard Bluetooth media
/// commands (play/pause, next, previous) and iOS only delivers them to the app that
/// is "Now Playing". So while idle we play a silent loop to own Now Playing; this also
/// keeps the app alive in the background with no microphone open (no orange dot).
/// When another app plays music it takes over the gestures until it stops.
@MainActor
final class GestureManager: ObservableObject {

    enum Gesture: String, CaseIterable, Identifiable, Codable {
        case next, previous, playPause
        var id: String { rawValue }
        var label: String {
            switch self {
            case .next: return L("Next track", "Siguiente canción")
            case .previous: return L("Previous track", "Canción anterior")
            case .playPause: return L("Play / Pause", "Play / Pausa")
            }
        }
    }

    /// Last gesture received (any kind), to find out which touch sends what
    @Published private(set) var lastGesture: String = "—"
    @Published private(set) var isActive = false

    var trigger: Gesture = .next
    var onTrigger: (() -> Void)?

    private var silentPlayer: AVAudioPlayer?
    private var beepUp: AVAudioPlayer?
    private var beepDown: AVAudioPlayer?
    private var targets: [(MPRemoteCommand, Any)] = []
    private var otherAudioTimer: Timer?
    private var interruptionObserver: NSObjectProtocol?

    // MARK: - Start / stop

    func start() {
        guard !isActive else { return }
        isActive = true
        let center = MPRemoteCommandCenter.shared()
        func add(_ command: MPRemoteCommand, _ gesture: Gesture) {
            command.isEnabled = true
            let token = command.addTarget { [weak self] _ in
                Task { @MainActor in self?.received(gesture) }
                return .success
            }
            targets.append((command, token))
        }
        add(center.nextTrackCommand, .next)
        add(center.previousTrackCommand, .previous)
        add(center.togglePlayPauseCommand, .playPause)
        add(center.playCommand, .playPause)
        add(center.pauseCommand, .playPause)

        enterIdle()

        // When music from another app stops, take the gestures back
        otherAudioTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.reclaimIfFree() }
        }
        // Music started in another app: keep a quiet mixable loop so iOS doesn't
        // suspend us (connection + taking the gestures back later need us alive)
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .began else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                Task { @MainActor in self?.enterIdle() }
            }
        }
    }

    func stop() {
        guard isActive else { return }
        isActive = false
        otherAudioTimer?.invalidate()
        otherAudioTimer = nil
        for (command, token) in targets { command.removeTarget(token) }
        targets.removeAll()
        if let o = interruptionObserver { NotificationCenter.default.removeObserver(o) }
        interruptionObserver = nil
        silentPlayer?.stop()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    // MARK: - Idle (waiting for a gesture)

    /// High-quality output, no mic, owns Now Playing
    func enterIdle() {
        guard isActive else { return }
        let session = AVAudioSession.sharedInstance()
        // Music playing in another app: mix with it (never interrupt it); it owns the gestures for now
        let shared = session.isOtherAudioPlaying
        try? session.setCategory(.playback, mode: .default, options: shared ? [.mixWithOthers] : [])
        try? session.setActive(true)
        playSilence(ownNowPlaying: !shared)
    }

    private var isIdleCategory: Bool {
        AVAudioSession.sharedInstance().category == .playback
    }

    private func reclaimIfFree() {
        guard isActive, isIdleCategory else { return }
        let session = AVAudioSession.sharedInstance()
        let mixing = session.categoryOptions.contains(.mixWithOthers)
        if mixing && !session.isOtherAudioPlaying {
            enterIdle()          // music stopped: take the gestures back
        } else if !(silentPlayer?.isPlaying ?? false) {
            enterIdle()          // our loop was stopped (interruption): stay alive
        }
    }

    private func playSilence(ownNowPlaying: Bool) {
        if silentPlayer == nil {
            silentPlayer = try? AVAudioPlayer(data: Self.wav(seconds: 1, frequency: 0))
            silentPlayer?.numberOfLoops = -1
        }
        silentPlayer?.play()
        guard ownNowPlaying else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: "AirClaude",
            MPMediaItemPropertyArtist: L("Gesture to talk", "Gesto para hablar"),
            MPNowPlayingInfoPropertyPlaybackRate: 1.0,
        ]
    }

    // MARK: - Gestures

    private func received(_ gesture: Gesture) {
        lastGesture = gesture.label
        print("[Gesture] \(gesture.label)")
        if gesture == trigger { onTrigger?() }
    }

    // MARK: - Feedback beeps

    func beepStart() { play(&beepUp, freq: 880) }
    func beepStop() { play(&beepDown, freq: 520) }

    private func play(_ player: inout AVAudioPlayer?, freq: Double) {
        if player == nil { player = try? AVAudioPlayer(data: Self.wav(seconds: 0.12, frequency: freq)) }
        player?.currentTime = 0
        player?.play()
    }

    /// 16-bit mono PCM WAV in memory (frequency 0 = silence)
    private static func wav(seconds: Double, frequency: Double) -> Data {
        let rate = 22050
        let n = Int(Double(rate) * seconds)
        var samples = Data(capacity: n * 2)
        for i in 0..<n {
            var v: Int16 = 0
            if frequency > 0 {
                let t = Double(i) / Double(rate)
                let fade = min(1, min(Double(i), Double(n - i)) / 300) // avoid clicks
                v = Int16(sin(2 * .pi * frequency * t) * 9000 * fade)
            }
            withUnsafeBytes(of: v.littleEndian) { samples.append(contentsOf: $0) }
        }
        var d = Data()
        func u32(_ x: UInt32) { withUnsafeBytes(of: x.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ x: UInt16) { withUnsafeBytes(of: x.littleEndian) { d.append(contentsOf: $0) } }
        d.append("RIFF".data(using: .ascii)!); u32(UInt32(36 + samples.count))
        d.append("WAVEfmt ".data(using: .ascii)!); u32(16); u16(1); u16(1)
        u32(UInt32(rate)); u32(UInt32(rate * 2)); u16(2); u16(16)
        d.append("data".data(using: .ascii)!); u32(UInt32(samples.count))
        d.append(samples)
        return d
    }
}
