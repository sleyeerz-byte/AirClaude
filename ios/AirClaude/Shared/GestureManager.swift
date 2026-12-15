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
        guard isActive, !AudioSessionManager.shared.standby else { return }
        let session = AVAudioSession.sharedInstance()
        // Music playing in another app: mix with it (never interrupt it); it owns the gestures for now
        let shared = session.isOtherAudioPlaying
        // Coming back from listening/speaking: release the session first so ducked
        // music goes back to full volume and paused music is told it can resume
        if session.category != idleCategory || session.mode != .default || session.categoryOptions.contains(.duckOthers) {
            silentPlayer?.stop()
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
        }
        if shared {
            sharedSince = Date()
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        }
        if keepMicReady {
            // Record-capable but no mic running: output stays high quality (A2DP), and iOS
            // lets us turn the mic on later from the background (locked iPhone, double nod)
            var options: AVAudioSession.CategoryOptions = [.allowBluetoothA2DP, .defaultToSpeaker]
            if shared { options.insert(.mixWithOthers) }
            try? session.setCategory(.playAndRecord, mode: .default, options: options)
        } else {
            try? session.setCategory(.playback, mode: .default, options: shared ? [.mixWithOthers] : [])
        }
        try? session.setActive(true)
        playSilence(ownNowPlaying: !shared)
    }

    /// Keep the session record-capable while idle, so listening can start with the screen locked
    var keepMicReady = false
    private var idleCategory: AVAudioSession.Category { keepMicReady ? .playAndRecord : .playback }

    private var isIdleCategory: Bool {
        let s = AVAudioSession.sharedInstance()
        return s.category == idleCategory && s.mode == .default
    }

    private var sharedSince = Date.distantPast
    private var freeChecks = 0

    private func reclaimIfFree() {
        guard isActive, isIdleCategory else { return }
        let session = AVAudioSession.sharedInstance()
        let mixing = session.categoryOptions.contains(.mixWithOthers)
        if mixing && !session.isOtherAudioPlaying {
            // Music stopped: take the gestures back. Wait for two checks in a row and a
            // few seconds after a turn, so a music app that is just resuming isn't cut off
            freeChecks += 1
            if freeChecks >= 2 && Date().timeIntervalSince(sharedSince) > 5 {
                freeChecks = 0
                enterIdle()
            }
        } else {
            freeChecks = 0
            if !(silentPlayer?.isPlaying ?? false) {
                enterIdle()      // our loop was stopped (interruption): stay alive
            }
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

    // Soft two-note chimes (bell-like: a few harmonics with an exponential decay)
    // instead of plain sine beeps. Rising = "I'm listening", falling = "done".
    func beepStart() { play(Self.upChime, keep: &beepUp) }    // E5 → B5
    func beepStop() { play(Self.downChime, keep: &beepDown) }  // B5 → E5

    /// How long a chime lasts: wait this long before changing the audio route
    static let chimeDuration: TimeInterval = 0.42

    private static let upChime = chime([(659.25, 0), (987.77, 0.075)])
    private static let downChime = chime([(987.77, 0), (659.25, 0.075)])

    /// A new player every time: one created before an audio route change (iPhone mic ↔
    /// AirPods mic) can stay silent afterwards. If iOS refuses to play, try once more.
    private func play(_ data: Data, keep player: inout AVAudioPlayer?, retry: Bool = true) {
        let p = try? AVAudioPlayer(data: data)
        p?.volume = 0.8
        p?.prepareToPlay()
        player = p
        if p?.play() != true {
            print("[Beep] Not played, retrying")
            guard retry else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                guard let self else { return }
                if data == Self.upChime { self.play(data, keep: &self.beepUp, retry: false) }
                else { self.play(data, keep: &self.beepDown, retry: false) }
            }
        }
    }

    private static func chime(_ notes: [(freq: Double, at: Double)]) -> Data {
        let rate = 44100.0
        let length = (notes.map(\.at).max() ?? 0) + 0.32
        let n = Int(rate * length)
        var buffer = [Double](repeating: 0, count: n)
        for note in notes {
            let start = Int(note.at * rate)
            for i in start..<n {
                let t = Double(i - start) / rate
                let attack = min(1, t / 0.004)            // 4 ms: soft, no click
                let decay = exp(-t / 0.09)                // short bell tail
                let tone = sin(2 * .pi * note.freq * t)
                    + 0.28 * sin(2 * .pi * note.freq * 2 * t) * exp(-t / 0.04)
                    + 0.08 * sin(2 * .pi * note.freq * 3.01 * t) * exp(-t / 0.025)
                buffer[i] += tone * attack * decay
            }
        }
        // Fade the very end to silence and normalise to a gentle level
        let peak = buffer.map(abs).max() ?? 1
        let tail = Int(rate * 0.02)
        let samples = buffer.enumerated().map { i, v -> Int16 in
            let fadeOut = i > n - tail ? Double(n - i) / Double(tail) : 1
            return Int16(v / peak * 11000 * fadeOut)
        }
        return wav(samples: samples, rate: Int(rate))
    }

    /// 16-bit mono PCM WAV in memory (frequency 0 = silence)
    private static func wav(seconds: Double, frequency: Double) -> Data {
        let rate = 22050
        let n = Int(Double(rate) * seconds)
        let values = (0..<n).map { i -> Int16 in
            guard frequency > 0 else { return 0 }
            let t = Double(i) / Double(rate)
            let fade = min(1, min(Double(i), Double(n - i)) / 300) // avoid clicks
            return Int16(sin(2 * .pi * frequency * t) * 9000 * fade)
        }
        return wav(samples: values, rate: rate)
    }

    private static func wav(samples values: [Int16], rate: Int) -> Data {
        var samples = Data(capacity: values.count * 2)
        for v in values { withUnsafeBytes(of: v.littleEndian) { samples.append(contentsOf: $0) } }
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
