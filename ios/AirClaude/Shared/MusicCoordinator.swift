import Foundation
import AVFoundation
import MediaPlayer

/// Apple Music while using AirClaude.
///
/// While Apple Music plays, iOS sends the AirPods gestures to it, so a double press
/// skips to the next song instead of reaching us. We watch Apple Music: when it jumps
/// to the next song in the middle of one, with headphones on, we treat it as the
/// gesture: go back to the same song at the same second, pause, and call Claude.
/// When Claude is done we resume the music (like Siri does).
@MainActor
final class MusicCoordinator: NSObject {

    var onSkipGesture: (() -> Void)?
    /// Only for the default trigger (double press = next track)
    var detectSkips = true

    private let player = MPMusicPlayerController.systemMusicPlayer
    private var authorized = false
    private var pausedByUs = false
    private var ignoreUntil = Date.distantPast
    private var timer: Timer?

    // Last known state of Apple Music
    private var lastItem: MPMediaItem?
    private var lastIndex = 0
    private var lastTime: TimeInterval = 0
    private var lastDuration: TimeInterval = 0
    private var lastPlaying = false

    func start() {
        guard timer == nil else { return }
        MPMediaLibrary.requestAuthorization { status in
            Task { @MainActor in
                self.authorized = status == .authorized
                if self.authorized { self.observe() }
                print("[Music] Apple Music access: \(status.rawValue)")
            }
        }
    }

    private func observe() {
        guard timer == nil else { return }
        player.beginGeneratingPlaybackNotifications()
        NotificationCenter.default.addObserver(
            self, selector: #selector(itemChanged),
            name: .MPMusicPlayerControllerNowPlayingItemDidChange, object: player)
        snapshot()
        timer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.snapshot() }
        }
    }

    private func snapshot() {
        guard authorized else { return }
        lastItem = player.nowPlayingItem
        lastIndex = player.indexOfNowPlayingItem
        lastTime = player.currentPlaybackTime.isFinite ? player.currentPlaybackTime : 0
        lastDuration = lastItem?.playbackDuration ?? 0
        lastPlaying = player.playbackState == .playing
    }

    @objc private func itemChanged() {
        guard authorized else { return }
        let saved = lastItem, savedTime = lastTime, savedIndex = lastIndex
        let wasPlaying = lastPlaying
        let natural = lastDuration > 0 && savedTime >= lastDuration - 3

        guard Date() > ignoreUntil,
              detectSkips,
              let saved,
              let now = player.nowPlayingItem,
              now.persistentID != saved.persistentID,
              player.indexOfNowPlayingItem == savedIndex + 1,   // went forward one song
              !natural,                                         // not the song ending by itself
              wasPlaying || pausedByUs,
              headphonesConnected
        else { snapshot(); return }

        print("[Music] Next-song gesture detected: back to the song and calling Claude")
        ignoreUntil = Date().addingTimeInterval(2)
        player.pause()
        player.nowPlayingItem = saved
        player.currentPlaybackTime = savedTime
        if wasPlaying { pausedByUs = true }
        // Setting the song can start it again: make sure it stays paused at the right second
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self else { return }
            if self.pausedByUs { self.player.pause() }
            self.player.currentPlaybackTime = savedTime
            self.snapshot()
        }
        onSkipGesture?()
    }

    /// Pause Apple Music while Claude listens and answers
    func pauseForClaude() {
        guard authorized, player.playbackState == .playing else { return }
        print("[Music] Pausing Apple Music for Claude")
        ignoreUntil = Date().addingTimeInterval(1)
        player.pause()
        pausedByUs = true
    }

    /// Resume Apple Music if we paused it. Returns true when it resumed.
    @discardableResult
    func resumeAfterClaude() -> Bool {
        guard pausedByUs else { return false }
        pausedByUs = false
        ignoreUntil = Date().addingTimeInterval(1)
        player.play()
        return true
    }

    private var headphonesConnected: Bool {
        let ports: [AVAudioSession.Port] = [.bluetoothA2DP, .bluetoothHFP, .bluetoothLE, .headphones]
        return AVAudioSession.sharedInstance().currentRoute.outputs.contains { ports.contains($0.portType) }
    }
}
