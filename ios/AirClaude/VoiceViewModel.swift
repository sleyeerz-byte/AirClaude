import Foundation
import Combine
import AVFoundation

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
    @Published var config: ClaudeConfig {
        didSet {
            bridge.updateConfig(config)
            speech.setPauseThreshold(config.speechPauseThreshold)
            config.save()
            if oldValue.gestureActivation != config.gestureActivation
                || oldValue.gestureTrigger != config.gestureTrigger {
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
    @Published var transcript: [TranscriptMessage] = []
    @Published var liveText = ""
    @Published var isConnected = false
    @Published var networkAvailable = true

    let bridge: ClaudeBridge
    let speech = SpeechManager()
    let gestures = GestureManager()

    private var cancellables = Set<AnyCancellable>()
    private var waitingReply = false
    private var replyTimeout: DispatchWorkItem?
    private var pending: (text: String, at: Date)?
    private var wantsListening = false
    private var watchdog: Timer?
    private var wakeArmedUntil: Date?

    var gestureMode: Bool { config.gestureActivation }

    init() {
        let firstLaunch = UserDefaults.standard.data(forKey: "ClaudeConfig") == nil
        var cfg = ClaudeConfig.load()
        if firstLaunch { cfg.gestureActivation = true }   // AirPods: double press by default
        self.config = cfg
        self.bridge = ClaudeBridge(config: cfg)
        speech.setPauseThreshold(cfg.speechPauseThreshold)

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
        bridge.onReply = { [weak self] text, audioUrl in
            Task { @MainActor in self?.handleReply(text, audioUrl: audioUrl) }
        }
        bridge.onDisconnect = { [weak self] in
            Task { @MainActor in self?.state = .disconnected }
        }
        speech.onSpeechPause = { [weak self] text in
            Task { @MainActor in self?.heard(text) }
        }
        gestures.onTrigger = { [weak self] in self?.handleGesture() }

        NotificationCenter.default.publisher(for: .audioInterruptionBegan)
            .sink { [weak self] _ in
                guard let self else { return }
                self.speech.stopListening()
                self.speech.stopSpeaking()
                if self.state != .thinking { self.state = .idle }
            }
            .store(in: &cancellables)

        applyActivationMode()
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
        speech.stopListening()
        speech.stopSpeaking()
        bridge.disconnect()
        state = .disconnected
    }

    // MARK: - Activation

    func applyActivationMode() {
        if gestureMode {
            gestures.trigger = GestureManager.Gesture(rawValue: config.gestureTrigger) ?? .next
            wantsListening = false
            if speech.isListening { speech.stopListening(); state = .idle }
            gestures.start()
            gestures.enterIdle()
        } else {
            gestures.stop()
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

    func handleGesture() {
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
        } else {
            gestures.beepStart()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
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
    }

    // MARK: - Listening

    func startListening() {
        if speech.isSpeaking { speech.stopSpeaking() }
        wantsListening = !gestureMode
        if wantsListening { startWatchdog() }
        do {
            try speech.startListening()
            state = .listening
        } catch {
            print("[AirClaude] Mic error: \(error)")
        }
    }

    private func resumeAfterTurn() {
        if gestureMode {
            if state != .thinking { state = isConnected ? .idle : .disconnected }
            gestures.enterIdle()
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
        if gestureMode { ask(text); return }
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

    func ask(_ text: String) {
        guard !waitingReply else { return }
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

    private func send(_ text: String) {
        waitingReply = true
        state = .thinking
        let payload = L(
            "[From AirPods: voice only, no camera. Reply briefly in English; it is read aloud.]",
            "[Desde AirPods: solo voz, sin cámara. Responde breve y en español; se lee en voz alta.]"
        ) + "\n\n\(text)"
        bridge.sendMessage(text: payload, source: "airpods") { [weak self] _ in
            guard let self, self.waitingReply else { return }
            self.waitingReply = false
            self.replyTimeout?.cancel()
            self.pending = (text, Date())
            self.notice(L("The connection dropped. I'll resend it when it's back.", "Se cortó la conexión. Lo reenvío en cuanto vuelva."))
        }
        replyTimeout?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.waitingReply else { return }
            self.waitingReply = false
            self.notice(L("I didn't get an answer. Please ask again.", "No me llegó la respuesta. Pregúntamelo otra vez."))
        }
        replyTimeout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 150, execute: work)
    }

    @discardableResult
    private func flushPending() -> Bool {
        guard let p = pending else { return false }
        pending = nil
        guard Date().timeIntervalSince(p.at) < 15 * 60 else { return false }
        send(p.text)
        return true
    }

    private func handleReply(_ text: String, audioUrl: String?) {
        // Replies go to every connected device: only speak the ones we asked for
        guard waitingReply else { return }
        waitingReply = false
        replyTimeout?.cancel()
        transcript.append(TranscriptMessage(role: .assistant, text: text))
        state = .speaking
        if let audioUrl, let url = URL(string: audioUrl) {
            speech.playRemoteAudio(url: url) { [weak self] in
                Task { @MainActor in self?.afterSpeaking() }
            }
        } else {
            speech.speak(text)
            whenSpeechEnds { [weak self] in self?.afterSpeaking() }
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
