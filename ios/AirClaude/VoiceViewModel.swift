import Foundation
import Combine
import AVFoundation
import UIKit

enum VoiceState {
    case disconnected, idle, listening, thinking, speaking

    var label: String {
        switch self {
        case .disconnected: return L("Disconnected", "Desconectado")
        case .idle: return L("Ready", "Listo")
        case .listening: return L("Listening", "Escuchando")
        case .thinking: return L("Thinking", "Pensando")
        case .speaking: return L("Speaking", "Hablando")
        }
    }
}

/// Voice-only Claude for AirPods (or any headset): no camera.
/// Connects to the AirClaude channel server running next to Claude Code on your Mac.
@MainActor
final class VoiceViewModel: ObservableObject {
    /// One instance for the screen and for Siri / Shortcuts / Action button
    static let shared = VoiceViewModel()

    @Published var config: ClaudeConfig {
        didSet {
            bridge.updateConfig(config)
            speech.setPauseThreshold(config.speechPauseThreshold)
            config.save()
            if oldValue.gestureActivation != config.gestureActivation
                || oldValue.gestureTrigger != config.gestureTrigger
                || oldValue.nodActivation != config.nodActivation {
                applyActivationMode()
            }
        }
    }
    @Published var language: AppLanguage = AppLanguage.current {
        didSet {
            AppLanguage.current = language
            speech.reloadLanguage()
            if gestureMode { gestures.enterIdle() } else if isConnected { startListening() }
        }
    }
    @Published var state: VoiceState = .disconnected
    @Published var nodStatus: HeadGestureManager.Status = .off
    let nod = HeadGestureManager()
    @Published var transcript: [TranscriptMessage] = []
    @Published var liveText = ""
    @Published var isConnected = false
    @Published var networkAvailable = true
    /// AirClaude only listens through AirPods (or other Bluetooth earphones with a mic)
    @Published var airPodsConnected = false
    private var routeObserver: NSObjectProtocol?

    private func refreshAirPods() {
        let ports: [AVAudioSession.Port] = [.bluetoothA2DP, .bluetoothHFP, .bluetoothLE]
        let now = AVAudioSession.sharedInstance().currentRoute.outputs.contains { ports.contains($0.portType) }
            || AudioSessionManager.shared.onBluetoothMic
        if now != airPodsConnected { print("[AirClaude] AirPods \(now ? "connected" : "disconnected")") }
        airPodsConnected = now
    }
    /// Something the user should see (missing permission, mic not ready…)
    @Published var problem: Problem?

    struct Problem: Equatable {
        enum Action { case openAppSettings }
        let text: String
        var action: Action? = nil
    }

    let bridge: ClaudeBridge
    let speech = SpeechManager()
    let gestures = GestureManager()
    let music = MusicCoordinator()

    private var cancellables = Set<AnyCancellable>()
    private var waitingReply = false
    private var replyTimeout: DispatchWorkItem?
    private var pending: (text: String, at: Date)?
    private var wantsListening = false
    private var watchdog: Timer?
    private var wakeArmedUntil: Date?
    private var listenStartedAt = Date.distantPast
    private var listenRetries = 0
    private var musicGuard: Timer?

    var gestureMode: Bool { config.gestureActivation }

    init() {
        let firstLaunch = UserDefaults.standard.data(forKey: "ClaudeConfig") == nil
        var cfg = ClaudeConfig.load()
        if firstLaunch { cfg.gestureActivation = true }   // AirPods: double press by default
        self.config = cfg
        self.bridge = ClaudeBridge(config: cfg)
        speech.setPauseThreshold(cfg.speechPauseThreshold)

        refreshAirPods()
        routeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refreshAirPods() }
        }
        bridge.$isConnected.receive(on: RunLoop.main).assign(to: &$isConnected)
        bridge.$networkAvailable.receive(on: RunLoop.main).assign(to: &$networkAvailable)
        speech.$transcribedText.receive(on: RunLoop.main).assign(to: &$liveText)

        bridge.onStatus = { [weak self] status in
            Task { @MainActor in
                guard let self, status == "connected" else { return }
                if self.state == .disconnected { self.state = .idle }
                if self.flushPending() { return }
                if !self.speech.isListening && !self.speech.isSpeaking && !self.waitingReply {
                    self.resumeAfterTurn()
                }
            }
        }
        bridge.onReply = { [weak self] text, audioUrl, images, tokens, id in
            Task { @MainActor in self?.handleReply(text, audioUrl: audioUrl, images: images, tokens: tokens, id: id) }
        }
        bridge.onInterim = { [weak self] text, audioUrl in
            Task { @MainActor in self?.handleInterim(text, audioUrl: audioUrl) }
        }
        bridge.onTokens = { [weak self] id, tokens in
            Task { @MainActor in
                guard let self, let i = self.transcript.lastIndex(where: { $0.replyId == id }) else { return }
                self.transcript[i].tokens = tokens
            }
        }
        bridge.onDisconnect = { [weak self] in
            Task { @MainActor in self?.state = .disconnected }
        }
        speech.onListeningFailed = { [weak self] reason in
            Task { @MainActor in self?.listeningCut(reason) }
        }
        speech.onSpeechPause = { [weak self] text in
            Task { @MainActor in self?.heard(text) }
        }
        gestures.onTrigger = { [weak self] in self?.handleGesture() }
        nod.onStatus = { [weak self] in self?.nodStatus = $0 }
        bridge.onSettings = { [weak self] json in
            Task { @MainActor in
                if let on = json["nod"] as? Bool { self?.setNodActivation(on, sync: false) }
            }
        }
        nod.onDoubleNod = { [weak self] in
            guard let self, self.gestureMode, !self.speech.isListening, !self.speech.isSpeaking, !self.waitingReply else { return }
            print("[Nod] Double nod: start listening")
            self.handleGesture()
        }
        // Shake the head ("no"): Claude stops talking (or stops listening)
        nod.onShake = { [weak self] in
            guard let self, self.gestureMode else { return }
            if self.state == .speaking || self.speech.isSpeaking {
                print("[Shake] Stop talking")
                self.speech.stopSpeaking()
                self.state = self.waitingReply ? .thinking : .idle   // only the notice was cut
                self.gestures.beepStop()
                self.resumeAfterTurn()
            } else if self.state == .listening {
                print("[Shake] Cancel listening")
                self.speech.stopListening()
                self.gestures.beepStop()
                self.state = .idle
                self.resumeAfterTurn()
            }
        }
        // Apple Music playing: the double press skips the song; MusicCoordinator undoes it and calls us
        music.onSkipGesture = { [weak self] in self?.handleGesture() }

        NotificationCenter.default.publisher(for: .audioInterruptionBegan)
            .sink { [weak self] _ in
                guard let self else { return }
                print("[AirClaude] Audio interruption began (state: \(self.state))")
                if self.state == .listening {
                    self.speech.stopListening()
                    self.listeningCut("audio interruption")
                    return
                }
                self.speech.stopListening()
                self.speech.stopSpeaking()
                if self.state != .thinking { self.state = .idle }
            }
            .store(in: &cancellables)

        applyActivationMode()
    }

    // MARK: - Permissions

    /// Microphone + speech recognition. Without speech recognition the mic starts and stops at once.
    func requestPermissions() async {
        let speechOK = await speech.requestAuthorization()
        let micOK = await AVAudioApplication.requestRecordPermission()
        if !speechOK || !micOK {
            problem = Problem(
                text: L("AirClaude needs Microphone and Speech Recognition access to hear you.",
                        "AirClaude necesita permiso de Micrófono y Reconocimiento de voz para escucharte."),
                action: .openAppSettings)
        } else if problem?.action == .openAppSettings {
            problem = nil
        }
    }

    private func flash(_ text: String) {
        let p = Problem(text: text)
        problem = p
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            if self?.problem == p { self?.problem = nil }
        }
    }

    // MARK: - Chat

    /// Typed message from the chat box
    func sendTyped(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !waitingReply else { return }
        if speech.isListening { speech.stopListening() }
        if speech.isSpeaking { speech.stopSpeaking() }
        ask(t)
    }

    func clearChat() {
        transcript.removeAll()
    }

    // MARK: - Connection

    func connect() {
        bridge.mode = .channel
        bridge.connectWebSocket()
    }

    func disconnect() {
        wantsListening = false
        pending = nil
        replyTimeout?.cancel()
        afterInterim = []
        interimToken = nil
        speech.stopListening()
        speech.stopSpeaking()
        bridge.disconnect()
        state = .disconnected
    }

    // MARK: - Activation

    // MARK: Pocket mode (mic kept on so a nod works with the iPhone locked or in another app)

    private var activeObserver: NSObjectProtocol?

    // Battery: the standby mic and head tracking switch off by themselves when they can't be
    // useful (no Mac connection, e.g. on a flight; AirPods out; Low Power Mode). iOS won't let us
    // turn the mic back on from the background, so they come back when you open AirClaude.
    private var pocketWatch: Timer?
    private var pocketAsleep = false
    private var disconnectedSince: Date?
    private var noAirPodsSince: Date?

    private var pocketSleepReason: String? {
        let now = Date()
        if ProcessInfo.processInfo.isLowPowerModeEnabled { return "Low Power Mode" }
        if isConnected { disconnectedSince = nil } else if disconnectedSince == nil { disconnectedSince = now }
        if let d = disconnectedSince, now.timeIntervalSince(d) > 90 { return "no Mac connection" }
        let ports: [AVAudioSession.Port] = [.bluetoothA2DP, .bluetoothHFP, .bluetoothLE]
        let airPods = AVAudioSession.sharedInstance().currentRoute.outputs.contains { ports.contains($0.portType) }
        if airPods { noAirPodsSince = nil } else if noAirPodsSince == nil { noAirPodsSince = now }
        if let d = noAirPodsSince, now.timeIntervalSince(d) > 30 { return "AirPods not connected" }
        return nil
    }

    private func checkPocket() {
        guard gestureMode, config.nodActivation, !speech.isListening, !speech.isSpeaking, !waitingReply else { return }
        if let reason = pocketSleepReason {
            guard !pocketAsleep else { return }
            pocketAsleep = true
            print("[AirClaude] Pocket mode asleep (\(reason)): mic and head tracking off")
            stopPocketMic()
            nod.stop()
        } else if pocketAsleep {
            // Try to wake up; from the background iOS may refuse the mic until the app is opened
            print("[AirClaude] Pocket mode waking up")
            pocketAsleep = false
            nod.start()
            startPocketMic()
        }
    }

    private func startPocketMic() {
        guard !speech.isListening, !speech.isSpeaking else { return }
        if pocketWatch == nil {
            pocketWatch = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.checkPocket() }
            }
        }
        if let reason = pocketSleepReason, ProcessInfo.processInfo.isLowPowerModeEnabled || reason != "no Mac connection" {
            pocketAsleep = true
            nod.stop()
            print("[AirClaude] Pocket mode not started (\(reason))")
            return
        }
        do {
            try speech.startStandby()
            pocketAsleep = false
            print("[AirClaude] Pocket mic on")
        } catch {
            pocketAsleep = true   // retried when the app comes to the front
            print("[AirClaude] Pocket mic failed: \(error)")
        }
        if activeObserver == nil {
            // Calls or Siri stop the mic; it can only be turned back on with the app in front
            activeObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.gestureMode, self.config.nodActivation,
                          !self.speech.standbyAlive, !self.speech.isListening, !self.speech.isSpeaking,
                          !self.waitingReply else { return }
                    print("[AirClaude] Pocket mic restarting (app in front)")
                    self.disconnectedSince = nil   // give the Mac time to reconnect
                    self.noAirPodsSince = nil
                    self.nod.start()
                    self.startPocketMic()
                }
            }
        }
    }

    private func stopPocketMic() {
        if !config.nodActivation || !gestureMode { pocketWatch?.invalidate(); pocketWatch = nil }
        guard speech.standbyRunning else { return }
        speech.stopStandby()
        gestures.enterIdle()
        print("[AirClaude] Pocket mic off")
    }

    /// Double nod on/off. It only works in gesture mode, so turning it on switches to it.
    func setNodActivation(_ on: Bool, sync: Bool = true) {
        var c = config
        c.nodActivation = on
        if on { c.gestureActivation = true }
        if c.nodActivation != config.nodActivation || c.gestureActivation != config.gestureActivation { config = c }
        if sync { MacSettingsStore.shared.saveNod(on) }
    }

    func applyActivationMode() {
        if gestureMode {
            gestures.trigger = GestureManager.Gesture(rawValue: config.gestureTrigger) ?? .next
            music.detectSkips = gestures.trigger == .next
            music.start()
            wantsListening = false
            if speech.isListening { speech.stopListening(); state = .idle }
            gestures.start()
            gestures.enterIdle()
            if config.nodActivation { nod.start(); startPocketMic() } else { nod.stop(); stopPocketMic() }
        } else {
            gestures.stop()
            nod.stop()
            stopPocketMic()
            try? AudioSessionManager.shared.configureForVoiceChat()
            if isConnected { startListening() }
        }
    }

    /// Big button on screen does the same as the AirPods gesture
    func mainButton() {
        if gestureMode { handleGesture(); return }
        if speech.isListening {
            wantsListening = false
            speech.stopListening()
            state = .idle
        } else if speech.isSpeaking {
            speech.stopSpeaking()
            startListening()
        } else {
            startListening()
        }
    }

    /// From Siri, Shortcuts or the Action button: works while music plays,
    /// when the AirPods gesture goes to the music app instead
    func talkFromShortcut() {
        guard gestureMode else {
            if !speech.isListening { startListening() }
            return
        }
        print("[AirClaude] Started from Siri / Shortcut")
        handleGesture(startDelay: 1.5)   // let Siri finish and release the audio first
    }

    func handleGesture(startDelay: Double = GestureManager.chimeDuration + 0.05) {
        guard gestureMode else { return }
        if speech.isListening {
            let text = speech.transcribedText.trimmingCharacters(in: .whitespacesAndNewlines)
            speech.stopListening()
            gestures.beepStop()
            if text.isEmpty { resumeAfterTurn() } else { ask(text) }
        } else if speech.isSpeaking {
            speech.stopSpeaking()
            resumeAfterTurn()
        } else if waitingReply {
            gestures.beepStop()
        } else if !openingMic {
            openingMic = true
            music.pauseForClaude()
            listenRetries = 4
            Task { @MainActor in
                await speech.openAirPodsMic()
                openingMic = false
                guard gestureMode, !speech.isListening, !speech.isSpeaking, !waitingReply else { return }
                beepAndListen(startDelay: startDelay)
            }
        }
    }

    /// A gesture already opening the AirPods mic: a second one is ignored
    private var openingMic = false

    private func beepAndListen(startDelay: Double) {
        gestures.beepStart()
        DispatchQueue.main.asyncAfter(deadline: .now() + startDelay) { [weak self] in
            guard let self else { return }
            self.startListening()
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
                guard let self, self.gestureMode, self.speech.isListening,
                      self.speech.transcribedText.isEmpty else { return }
                self.speech.stopListening()
                self.gestures.beepStop()
                self.resumeAfterTurn()
            }
        }
    }

    // MARK: - Listening

    func startListening() {
        refreshAirPods()
        guard airPodsConnected else {
            print("[AirClaude] Not listening: no AirPods")
            flash(L("Connect your AirPods to talk to Claude.", "Conecta tus AirPods para hablar con Claude."))
            if gestureMode { gestures.beepStop() }
            state = isConnected ? .idle : .disconnected
            return
        }
        if speech.isSpeaking { speech.stopSpeaking() }
        wantsListening = !gestureMode
        if wantsListening { startWatchdog() }
        do {
            try speech.startListening()
            state = .listening
            listenStartedAt = Date()
            print("[AirClaude] Listening started")
            if gestureMode { guardMusicWhileListening() }
        } catch {
            print("[AirClaude] Mic error: \(error), retries left: \(listenRetries)")
            if gestureMode && listenRetries > 0 {
                // Siri (or a call) is still holding the mic: wait and try again
                listenRetries -= 1
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                    guard let self, !self.speech.isListening, self.state != .thinking,
                          self.state != .speaking else { return }
                    self.music.pauseForClaude()
                    self.startListening()
                }
                return
            }
            flash(L("The microphone isn't ready. Try again.", "El micrófono no está listo. Inténtalo otra vez."))
            if gestureMode { gestures.beepStop() }
            state = isConnected ? .idle : .disconnected
            if gestureMode { resumeAfterTurn() }
        }
    }

    /// Listening stopped by itself right after starting (typically Siri handing the audio
    /// back and resuming the music): try again instead of giving up
    private func listeningCut(_ reason: String) {
        guard state == .listening else { return }
        let early = Date().timeIntervalSince(listenStartedAt) < 4
        print("[AirClaude] Listening cut (\(reason)), early: \(early), retries left: \(listenRetries)")
        if gestureMode && early && listenRetries > 0 {
            listenRetries -= 1
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                guard let self, self.state == .listening, !self.speech.isListening else { return }
                self.music.pauseForClaude()
                self.startListening()
            }
            return
        }
        if gestureMode { gestures.beepStop() }
        state = isConnected ? .idle : .disconnected
        resumeAfterTurn()
    }

    /// Siri resumes the music a moment after handing over: keep it paused while we listen
    private func guardMusicWhileListening() {
        musicGuard?.invalidate()
        var ticks = 0
        musicGuard = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] t in
            Task { @MainActor in
                guard let self else { t.invalidate(); return }
                ticks += 1
                if self.state != .listening || ticks > 15 { t.invalidate(); return }
                self.music.pauseForClaude()
            }
        }
    }

    private func resumeAfterTurn() {
        if gestureMode {
            if state != .thinking { state = isConnected ? .idle : .disconnected }
            if state != .thinking && !waitingReply && music.resumeAfterClaude() {
                // Let Apple Music start first, so we mix with it instead of cutting it
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
                    self?.gestures.enterIdle()
                }
            } else {
                gestures.enterIdle()
            }
        } else if wantsListening || isConnected {
            startListening()
        }
    }

    /// Keeps the mic open in "Claude" mode (and the app alive in background)
    private func startWatchdog() {
        guard watchdog == nil else { return }
        watchdog = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.wantsListening, !self.gestureMode else { return }
                if !self.speech.isListening && !self.speech.isSpeaking && !self.waitingReply {
                    self.startListening()
                }
            }
        }
    }

    private func heard(_ text: String) {
        if gestureMode { gestures.beepStop(); ask(text); return }
        switch wakeWord(text) {
        case .some(let question) where !question.isEmpty: ask(question)
        default: startListening()   // not for Claude, or "Claude" alone (armed)
        }
    }

    // MARK: - Wake word ("Claude …")

    private static let wakeWords: Set<String> = ["claude", "claud", "clod", "clode", "cloud", "klod", "clau", "clot", "glod"]
    private static let fillers: Set<String> = ["oye", "hey", "ey", "hola", "ok", "okey", "okay", "oiga", "hi", "hello", "yo"]

    /// Returns the question, "" when only armed, nil when not addressed to Claude
    private func wakeWord(_ text: String) -> String? {
        if let until = wakeArmedUntil, until > Date() { wakeArmedUntil = nil; return text }
        let words = text.split(separator: " ").map(String.init)
        let norm = words.map {
            $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                .trimmingCharacters(in: .punctuationCharacters)
        }
        var i = 0
        while i < norm.count, Self.fillers.contains(norm[i]) { i += 1 }
        guard i < norm.count, Self.wakeWords.contains(norm[i]) else { return nil }
        let q = words[(i + 1)...].joined(separator: " ")
            .trimmingCharacters(in: CharacterSet.whitespaces.union(.punctuationCharacters))
        if q.isEmpty { wakeArmedUntil = Date().addingTimeInterval(8) }
        return q
    }

    // MARK: - Asking

    private static let noiseWords: Set<String> = ["eh", "em", "ehm", "mm", "mmm", "hm", "hmm", "ah", "oh", "uh", "um", "uhm"]

    /// Nothing to answer: no letters, or only sounds ("ok", "vale", "sí" are real answers and go through)
    static func isNoise(_ text: String) -> Bool {
        let words = text.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init)
        return words.allSatisfy { noiseWords.contains($0) || $0.count < 2 }
    }

    func ask(_ text: String) {
        guard !waitingReply else { return }
        // A cough, "eh…" or an accidental gesture: don't spend a whole Claude turn on it
        guard !Self.isNoise(text) else {
            print("[AirClaude] Ignored noise: \(text)")
            liveText = ""
            resumeAfterTurn()
            return
        }
        transcript.append(TranscriptMessage(role: .user, text: text))
        liveText = ""
        guard bridge.isConnected else {
            pending = (text, Date())
            notice(networkAvailable
                   ? L("Connecting to your Mac. I'll answer as soon as it connects.",
                       "Conectando con el Mac. Te respondo en cuanto conecte.")
                   : L("No connection. I'll send it as soon as you're back online.",
                       "Sin conexión. Lo envío en cuanto actives los datos."))
            return
        }
        send(text)
    }

    /// Music came back while Claude was thinking: pause it again just for the answer
    private var musicBackWhileThinking = false

    private func send(_ text: String) {
        waitingReply = true
        state = .thinking
        musicWhileThinking()
        // The rules (short, spoken, friendly, Chrome for websites) live once in the channel
        // instructions; repeating them here cost ~150 tokens per message, kept for the whole session.
        // Only the language of what you said goes along.
        bridge.sendMessage(text: text, source: "airpods", lang: speech.detectedLanguage) { [weak self] _ in
            guard let self, self.waitingReply else { return }
            self.waitingReply = false
            self.replyTimeout?.cancel()
            self.pending = (text, Date())
            self.notice(L("The connection dropped. I'll resend it when it's back.", "Se cortó la conexión. Lo reenvío en cuanto vuelva."))
        }
        armReplyTimeout()
    }

    private func armReplyTimeout() {
        replyTimeout?.cancel()
        // Claude can take minutes (e.g. working in Chrome). Stop waiting after 5, but a later
        // answer is still read out when it arrives (see handleReply).
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.waitingReply else { return }
            self.waitingReply = false
            if self.state == .thinking { self.state = .idle; self.resumeAfterTurn() }
            self.notice(L("Claude is taking long. I'll read the answer when it arrives.",
                          "Claude está tardando. Te leo la respuesta en cuanto llegue."))
        }
        replyTimeout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 300, execute: work)
    }

    @discardableResult
    private func flushPending() -> Bool {
        guard let p = pending else { return false }
        pending = nil
        guard Date().timeIntervalSince(p.at) < 15 * 60 else { return false }
        send(p.text)
        return true
    }

    // MARK: "Give me a second" (said while Claude keeps working)

    private var interimToken: UUID?                 // the notice being said now
    private var afterInterim: [() -> Void] = []     // answers that arrived meanwhile

    private func handleInterim(_ text: String, audioUrl: String?) {
        guard waitingReply, !text.isEmpty else { return }
        transcript.append(TranscriptMessage(role: .assistant, text: text))
        armReplyTimeout()   // Claude is alive: count the wait again from here
        guard interimToken == nil, !speech.isListening, !speech.isSpeaking else { return }
        let token = UUID()
        interimToken = token
        let hadMusic = musicBackWhileThinking
        if hadMusic { musicBackWhileThinking = false; music.pauseForClaude() }
        DispatchQueue.main.asyncAfter(deadline: .now() + (hadMusic ? 0.5 : 0)) { [weak self] in
            guard let self, self.interimToken == token else { return }
            if let audioUrl, let url = URL(string: audioUrl) {
                self.speech.playRemoteAudio(url: url) { [weak self] in
                    Task { @MainActor in self?.interimEnded(token) }
                }
            } else {
                self.speech.speak(text)
                self.whenSpeechEnds { [weak self] in self?.interimEnded(token) }
            }
        }
        // A call or Siri can cut the audio without telling us: never hold the answer back
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
            guard let self, self.interimToken == token else { return }
            self.speech.stopSpeaking()
            self.interimEnded(token)
        }
    }

    private func interimEnded(_ token: UUID) {
        guard interimToken == token else { return }
        interimToken = nil
        let next = afterInterim
        afterInterim = []
        guard next.isEmpty else { next.forEach { $0() }; return }
        guard waitingReply, gestureMode else { return }
        musicWhileThinking()
        if !musicBackWhileThinking { gestures.enterIdle() }
    }

    private func handleReply(_ text: String, audioUrl: String?, images: [URL] = [], tokens: TokenUsage? = nil,
                             id: String? = nil) {
        if interimToken != nil {   // let the notice finish first
            afterInterim.append { [weak self] in
                self?.handleReply(text, audioUrl: audioUrl, images: images, tokens: tokens, id: id)
            }
            return
        }
        var reply = TranscriptMessage(role: .assistant, text: text)
        reply.images = images
        reply.tokens = tokens
        reply.replyId = id
        if !waitingReply {
            // A late answer (after the timeout): show it, and read it unless we're busy
            transcript.append(reply)
            guard !speech.isListening, !speech.isSpeaking else { return }
            print("[AirClaude] Late reply, reading it now")
            transcript.removeLast()
            waitingReply = true
        }
        waitingReply = false
        replyTimeout?.cancel()
        transcript.append(reply)
        state = .speaking
        let speak = { [weak self] in
            guard let self, self.state == .speaking else { return }
            if let audioUrl, let url = URL(string: audioUrl) {
                self.speech.playRemoteAudio(url: url) { [weak self] in
                    Task { @MainActor in self?.afterSpeaking() }
                }
            } else {
                self.speech.speak(text)
                self.whenSpeechEnds { [weak self] in self?.afterSpeaking() }
            }
        }
        if musicBackWhileThinking {
            musicBackWhileThinking = false
            music.pauseForClaude()
            // Let the music fade out before the answer starts
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { speak() }
        } else {
            speak()
        }
    }

    /// Claude can take a while: give the music back while we wait for the answer
    private func musicWhileThinking() {
        musicBackWhileThinking = false
        guard gestureMode, music.resumeAfterClaude() else { return }
        musicBackWhileThinking = true
        print("[Music] Resumed while Claude thinks")
        // Let Apple Music start first, so we mix with it instead of cutting it
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
            guard let self, self.state == .thinking else { return }
            self.gestures.enterIdle()
        }
    }

    private func notice(_ message: String) {
        transcript.append(TranscriptMessage(role: .assistant, text: message))
        state = .speaking
        speech.speakLocal(message)
        whenSpeechEnds { [weak self] in self?.afterSpeaking() }
    }

    private func afterSpeaking() {
        guard state == .speaking else { return }
        state = .idle
        resumeAfterTurn()
    }

    private func whenSpeechEnds(_ action: @escaping () -> Void) {
        speech.$isSpeaking
            .dropFirst()
            .filter { !$0 }
            .first()
            .receive(on: RunLoop.main)
            .sink { _ in action() }
            .store(in: &cancellables)
    }
}
