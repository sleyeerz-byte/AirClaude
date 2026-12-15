import Foundation
import AVFoundation

class AudioSessionManager {
    static let shared = AudioSessionManager()

    private init() {
        setupNotifications()
    }

    /// Configure for voice chat with Bluetooth mic support (Meta Ray-Ban glasses)
    /// Pocket mode: the iPhone mic stays on (muted for us) so listening can start with the
    /// iPhone locked or another app in front. iOS never lets a background app *turn on* the mic,
    /// only keep using it. While on, the session is never reconfigured.
    private(set) var standby = false

    /// airPods=false: A2DP output, iPhone mic (music stays high quality while waiting).
    /// airPods=true: AirPods mic (Bluetooth HFP) while you speak; audio drops to call quality.
    /// mixWithOthers: music/Instagram don't interrupt us (an interruption would stop the mic for good)
    func configureForStandby(airPods: Bool = false) throws {
        let session = AVAudioSession.sharedInstance()
        var options: AVAudioSession.CategoryOptions = [.allowBluetoothA2DP, .defaultToSpeaker, .mixWithOthers]
        if airPods { options.insert(.allowBluetooth) }
        try session.setCategory(.playAndRecord, mode: .default, options: options)
        try session.setActive(true)
        let wanted: AVAudioSession.Port = airPods ? .bluetoothHFP : .builtInMic
        if let port = session.availableInputs?.first(where: { $0.portType == wanted }) {
            try? session.setPreferredInput(port)
        } else if airPods {
            throw NSError(domain: "AudioSession", code: -4,
                          userInfo: [NSLocalizedDescriptionKey: "AirPods mic not available"])
        }
        standby = true
    }

    /// True when the mic in use is the AirPods (or other Bluetooth) one
    var onBluetoothMic: Bool {
        AVAudioSession.sharedInstance().currentRoute.inputs.contains {
            [.bluetoothHFP, .bluetoothLE].contains($0.portType)
        }
    }

    var currentInputName: String {
        AVAudioSession.sharedInstance().currentRoute.inputs.first?.portName ?? "none"
    }

    func endStandby() {
        standby = false
    }

    func configureForVoiceChat() throws {
        if standby { return }
        let session = AVAudioSession.sharedInstance()

        // .allowBluetooth = HFP (Hands-Free Profile) — enables Bluetooth MIC INPUT
        // .allowBluetoothA2DP = A2DP — high-quality Bluetooth OUTPUT only
        // .defaultToSpeaker = fallback to speaker when no Bluetooth connected
        // We need BOTH for glasses: mic input (HFP) + audio output (A2DP)
        try session.setCategory(
            .playAndRecord,
            mode: .voiceChat,
            // .duckOthers: music from another app keeps playing, just quieter, instead of
            // being interrupted (and maybe never resuming)
            options: [.defaultToSpeaker, .allowBluetooth, .allowBluetoothA2DP, .duckOthers]
        )
        try session.setActive(true)

        // If Ray-Ban glasses are connected via Bluetooth, prefer their mic
        routeToBluetoothMicIfAvailable()
    }

    /// Playback for Claude's spoken answer: good quality (A2DP, not call quality),
    /// music from another app ducks under it instead of stopping
    func configureForSpeaking() {
        if standby { return }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? session.setActive(true)
    }

    /// Route audio input to Bluetooth mic (glasses) if available
    func routeToBluetoothMicIfAvailable() {
        let session = AVAudioSession.sharedInstance()
        guard let availableInputs = session.availableInputs else {
            print("[Audio] No available inputs found")
            return
        }

        // Log all available inputs for debugging
        for input in availableInputs {
            print("[Audio] Available input: \(input.portName) type=\(input.portType.rawValue) uid=\(input.uid)")
        }

        // Log current route
        let currentRoute = session.currentRoute
        for input in currentRoute.inputs {
            print("[Audio] Current input route: \(input.portName) type=\(input.portType.rawValue)")
        }
        for output in currentRoute.outputs {
            print("[Audio] Current output route: \(output.portName) type=\(output.portType.rawValue)")
        }

        // Priority order: HFP first (best for mic), then any Bluetooth input
        let bluetoothTypes: [AVAudioSession.Port] = [.bluetoothHFP, .bluetoothA2DP, .bluetoothLE]
        for btType in bluetoothTypes {
            for input in availableInputs {
                if input.portType == btType {
                    do {
                        try session.setPreferredInput(input)
                        print("[Audio] ✅ Routed mic to Bluetooth: \(input.portName) (\(btType.rawValue))")
                        return
                    } catch {
                        print("[Audio] Failed to route to \(input.portName): \(error)")
                    }
                }
            }
        }

        // Also check for Ray-Ban by name as fallback
        for input in availableInputs {
            if input.portName.lowercased().contains("ray-ban") || input.portName.lowercased().contains("meta") {
                do {
                    try session.setPreferredInput(input)
                    print("[Audio] ✅ Routed mic to glasses by name: \(input.portName)")
                    return
                } catch {
                    print("[Audio] Failed to route to \(input.portName): \(error)")
                }
            }
        }

        print("[Audio] No Bluetooth mic found — using iPhone mic")
    }

    func deactivate() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func setupNotifications() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleInterruption),
            name: AVAudioSession.interruptionNotification,
            object: nil
        )

        // Monitor audio route changes (glasses connect/disconnect)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleRouteChange),
            name: AVAudioSession.routeChangeNotification,
            object: nil
        )
    }

    @objc private func handleRouteChange(notification: Notification) {
        guard let userInfo = notification.userInfo,
              let reasonValue = userInfo[AVAudioSessionRouteChangeReasonKey] as? UInt,
              let reason = AVAudioSession.RouteChangeReason(rawValue: reasonValue) else {
            return
        }

        switch reason {
        case .newDeviceAvailable:
            // New Bluetooth device connected — try to route mic to it
            print("[Audio] New audio device connected")
            routeToBluetoothMicIfAvailable()
        case .oldDeviceUnavailable:
            print("[Audio] Audio device disconnected — falling back to iPhone mic")
        default:
            break
        }
    }

    @objc private func handleInterruption(notification: Notification) {
        guard let userInfo = notification.userInfo,
              let typeValue = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue) else {
            return
        }

        switch type {
        case .began:
            NotificationCenter.default.post(name: .audioInterruptionBegan, object: nil)
        case .ended:
            if let optionsValue = userInfo[AVAudioSessionInterruptionOptionKey] as? UInt {
                let options = AVAudioSession.InterruptionOptions(rawValue: optionsValue)
                if options.contains(.shouldResume) {
                    try? configureForVoiceChat()
                    NotificationCenter.default.post(name: .audioInterruptionEnded, object: nil)
                }
            }
        @unknown default:
            break
        }
    }
}

extension Notification.Name {
    static let audioInterruptionBegan = Notification.Name("audioInterruptionBegan")
    static let audioInterruptionEnded = Notification.Name("audioInterruptionEnded")
}
