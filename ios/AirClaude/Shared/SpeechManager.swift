import Foundation
import Speech
import AVFoundation

// MARK: - ElevenLabs Voice Directory

struct ElevenLabsVoice: Identifiable, Codable, Hashable {
    let id: String
    let name: String
    let description: String
    let gender: String

    var icon: String {
        gender == "female" ? "person.crop.circle.fill" : "person.crop.circle"
    }

    static let allVoices: [ElevenLabsVoice] = [
        ElevenLabsVoice(id: "21m00Tcm4TlvDq8ikWAM", name: "Rachel", description: "Calm & warm", gender: "female"),
        ElevenLabsVoice(id: "29vD33N1CtxCmqQRPOHJ", name: "Drew", description: "Well-rounded", gender: "male"),
        ElevenLabsVoice(id: "2EiwWnXFnvU5JabPnv8n", name: "Clyde", description: "Deep & strong", gender: "male"),
        ElevenLabsVoice(id: "5Q0t7uMcjvnagumLfvZi", name: "Paul", description: "Ground news", gender: "male"),
        ElevenLabsVoice(id: "AZnzlk1XvdvUeBnXmlld", name: "Domi", description: "Assertive", gender: "female"),
        ElevenLabsVoice(id: "CYw3kZ02Hs0563khs1Fj", name: "Dave", description: "British conversational", gender: "male"),
        ElevenLabsVoice(id: "D38z5RcWu1voky8WS1ja", name: "Fin", description: "Irish", gender: "male"),
        ElevenLabsVoice(id: "EXAVITQu4vr4xnSDxMaL", name: "Sarah", description: "Soft & young", gender: "female"),
        ElevenLabsVoice(id: "ErXwobaYiN019PkySvjV", name: "Antoni", description: "Well-rounded", gender: "male"),
        ElevenLabsVoice(id: "MF3mGyEYCl7XYWbV9V6O", name: "Elli", description: "Young & emotional", gender: "female"),
    ]

    static func voice(for id: String) -> ElevenLabsVoice {
        allVoices.first { $0.id == id } ?? allVoices[0]
    }
}

// MARK: - ElevenLabs REST TTS Client (no package dependency)

class ElevenLabsTTSClient {
    private let apiKey: String
    private let session = URLSession.shared

    init(apiKey: String) {
        self.apiKey = apiKey
    }

    /// Synthesize with optimized latency settings
    func synthesize(text: String, voiceId: String) async throws -> Data {
        // Use streaming endpoint for lower time-to-first-byte
        let url = URL(string: "https://api.elevenlabs.io/v1/text-to-speech/\(voiceId)/stream")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("audio/mpeg", forHTTPHeaderField: "Accept")
        request.setValue(apiKey, forHTTPHeaderField: "xi-api-key")
        request.timeoutInterval = 15

        let body: [String: Any] = [
            "text": text,
            // Flash model — ~75% faster than multilingual_v2, still high quality
            "model_id": "eleven_flash_v2_5",
            "voice_settings": [
                "stability": 0.5,
                "similarity_boost": 0.75,
                "style": 0.0,
                "use_speaker_boost": true
            ],
            // Optimize for low latency
            "optimize_streaming_latency": 3
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else {
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            let errorBody = String(data: data, encoding: .utf8) ?? "unknown"
            throw NSError(domain: "ElevenLabs", code: statusCode,
                         userInfo: [NSLocalizedDescriptionKey: "ElevenLabs API error \(statusCode): \(errorBody)"])
        }

        return data
    }
}

// MARK: - Audio Player for MP3 data

class AudioDataPlayer: NSObject, AVAudioPlayerDelegate {
    static let shared = AudioDataPlayer()
    private var player: AVAudioPlayer?
    private var completion: (() -> Void)?

    func play(data: Data, completion: @escaping () -> Void) {
        self.completion = completion

        do {
            AudioSessionManager.shared.configureForSpeaking()

            player = try AVAudioPlayer(data: data)
            player?.delegate = self
            player?.play()
        } catch {
            print("[AudioPlayer] Error: \(error)")
            completion()
        }
    }

    func stop() {
        player?.stop()
        player = nil
        completion?()
        completion = nil
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            self.completion?()
            self.completion = nil
        }
    }
}

// MARK: - Speech Manager

@MainActor
class SpeechManager: NSObject, ObservableObject {
    // STT state
    @Published var transcribedText: String = ""
    @Published var isListening: Bool = false
    @Published var isSpeaking: Bool = false

    // STT
    // Language comes from AppLanguage (English by default)
    static var languageCode: String { AppLanguage.current.speechCode }
    private var speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: SpeechManager.languageCode))

    /// Call after changing AppLanguage.current
    func reloadLanguage() {
        if isListening { stopListening() }
        speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: SpeechManager.languageCode))
    }
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var audioEngine = AVAudioEngine()

    // TTS — ElevenLabs (direct REST, no package)
    private var elevenLabsClient: ElevenLabsTTSClient?
    private var elevenLabsVoiceId: String = "21m00Tcm4TlvDq8ikWAM" // Rachel default

    // Fallback TTS — Apple (if no ElevenLabs key)
    private let appleSynthesizer = AVSpeechSynthesizer()

    // Pause detection
    private var silenceTimer: Timer?
    private var pauseThreshold: TimeInterval = 1.5
    var onSpeechPause: ((String) -> Void)?
    /// Recognition stopped by itself (audio taken by Siri, another app, an error…)
    var onListeningFailed: ((String) -> Void)?
    var onSpeechFinished: (() -> Void)?

    override init() {
        super.init()
        appleSynthesizer.delegate = self
    }

    // MARK: - Configuration

    func configureElevenLabs(apiKey: String, voiceId: String? = nil) {
        if !apiKey.isEmpty {
            elevenLabsClient = ElevenLabsTTSClient(apiKey: apiKey)
            if let voiceId { elevenLabsVoiceId = voiceId }
            let voice = ElevenLabsVoice.voice(for: elevenLabsVoiceId)
            print("[Speech] ElevenLabs TTS configured (voice: \(voice.name))")
        } else {
            elevenLabsClient = nil
            print("[Speech] No ElevenLabs key — using Apple TTS fallback")
        }
    }

    func setVoice(_ voiceId: String) {
        elevenLabsVoiceId = voiceId
        let voice = ElevenLabsVoice.voice(for: voiceId)
        print("[Speech] Voice changed to: \(voice.name)")
    }

    // MARK: - Authorization

    func requestAuthorization() async -> Bool {
        let status = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
        return status == .authorized
    }

    // MARK: - STT (Apple Speech — on-device)

    /// Pocket mode: run the iPhone mic continuously; buffers are dropped unless we're listening
    private(set) var standbyRunning = false

    /// Listen through the AirPods mic (clearer than the iPhone mic in a pocket)
    var preferAirPodsMic = true
    private var onAirPodsMic = false

    func startStandby() throws {
        stopListening()
        stopStandby()
        try AudioSessionManager.shared.configureForStandby()
        try startStandbyEngine()
        standbyRunning = true
    }

    /// Moves the running mic to another input without ever leaving the recording state
    /// (iOS lets a background app keep the mic, but not turn it on from scratch)
    private func moveStandby(toAirPods airPods: Bool) -> Bool {
        do {
            try AudioSessionManager.shared.configureForStandby(airPods: airPods)
            audioEngine.stop()
            audioEngine.inputNode.removeTap(onBus: 0)
            try startStandbyEngine()
            onAirPodsMic = airPods
            print("[Speech] Standby mic moved to \(AudioSessionManager.shared.currentInputName)")
            return true
        } catch {
            print("[Speech] Could not move standby mic (airPods=\(airPods)): \(error)")
            return false
        }
    }

    private func startStandbyEngine() throws {
        audioEngine = AVAudioEngine()
        let input = audioEngine.inputNode
        let format = input.outputFormat(forBus: 0)
        print("[Speech] Standby mic: \(format.channelCount) ch, \(format.sampleRate) Hz")
        guard format.channelCount > 0 else {
            throw NSError(domain: "SpeechManager", code: -2,
                          userInfo: [NSLocalizedDescriptionKey: "Standby mic has no input"])
        }
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
            self?.recognitionRequest?.append(buffer)
        }
        audioEngine.prepare()
        try audioEngine.start()
    }

    func stopStandby() {
        guard standbyRunning else { return }
        standbyRunning = false
        onAirPodsMic = false
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        AudioSessionManager.shared.endStandby()
    }

    /// The engine dies on interruptions (calls, Siri); restarting it only works in the foreground
    var standbyAlive: Bool { standbyRunning && audioEngine.isRunning }

    /// Names the recognizer gets wrong without a hint ("Claude" → "clavo")
    static let hintWords = ["Claude", "Claude Code", "extensión de Claude", "Chrome", "Gmail",
                            "Google Calendar", "Google Drive", "YouTube", "WhatsApp", "Instagram",
                            "Spotify", "Apple Music", "Notion", "Figma", "Shopify", "AirPods", "Mac"]

    func startListening() throws {
        if standbyRunning {
            if isSpeaking { stopSpeaking() }
            guard audioEngine.isRunning else {
                throw NSError(domain: "SpeechManager", code: -3,
                              userInfo: [NSLocalizedDescriptionKey: "Standby mic stopped"])
            }
            if preferAirPodsMic && !onAirPodsMic && !moveStandby(toAirPods: true) {
                // Couldn't switch: make sure the iPhone mic is still running and use it
                if !audioEngine.isRunning && !moveStandby(toAirPods: false) {
                    throw NSError(domain: "SpeechManager", code: -3,
                                  userInfo: [NSLocalizedDescriptionKey: "Standby mic stopped"])
                }
            }
            startRecognition()
            return
        }
        // Stop any current speech first, then wait for audio session to settle
        if isSpeaking {
            stopSpeaking()
            // Give audio session time to transition before reconfiguring
            Thread.sleep(forTimeInterval: 0.15)
        }
        stopListening()

        // Reconfigure audio session for recording
        do { try AudioSessionManager.shared.configureForVoiceChat() }
        catch { print("[Speech] Audio session error: \(error)") }

        // Reset audio engine to pick up current route (iPhone mic vs Bluetooth)
        // A fresh engine every time: one created while the session was playback-only
        // (gesture idle, music) keeps a 0-channel input even after switching to the mic
        audioEngine = AVAudioEngine()

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.taskHint = .dictation
        request.contextualStrings = Self.hintWords

        if speechRecognizer?.supportsOnDeviceRecognition == true {
            request.requiresOnDeviceRecognition = false
        }

        recognitionRequest = request

        let inputNode = audioEngine.inputNode
        // Use the node's ACTUAL output format — this adapts to whatever
        // audio route is active (iPhone mic = 48kHz, Bluetooth HFP = 16kHz)
        let recordingFormat = inputNode.outputFormat(forBus: 0)

        // Guard against zero-channel format (happens during route transitions)
        print("[Speech] Input format: \(recordingFormat.channelCount) ch, \(recordingFormat.sampleRate) Hz")
        guard recordingFormat.channelCount > 0, recordingFormat.sampleRate > 0 else {
            throw NSError(domain: "SpeechManager", code: -1,
                         userInfo: [NSLocalizedDescriptionKey: L("The microphone isn't ready, try again", "El micrófono no está listo, inténtalo de nuevo")])
        }

        inputNode.installTap(onBus: 0, bufferSize: 4096, format: recordingFormat) { [weak self] buffer, _ in
            self?.recognitionRequest?.append(buffer)
        }

        audioEngine.prepare()
        try audioEngine.start()
        startRecognition(request)
    }

    private func startRecognition(_ existing: SFSpeechAudioBufferRecognitionRequest? = nil) {
        let request: SFSpeechAudioBufferRecognitionRequest
        if let existing { request = existing } else {
            request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            request.addsPunctuation = true
            request.taskHint = .dictation
        request.contextualStrings = Self.hintWords
            if speechRecognizer?.supportsOnDeviceRecognition == true { request.requiresOnDeviceRecognition = false }
            recognitionRequest = request
        }

        recognitionTask = speechRecognizer?.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor in
                guard let self else { return }
                if let result {
                    self.transcribedText = result.bestTranscription.formattedString
                    self.resetSilenceTimer()
                    if result.isFinal { self.handleFinalResult() }
                }
                if let error, self.isListening {
                    print("[Speech] Recognition stopped: \(error.localizedDescription)")
                    self.stopListening()
                    self.onListeningFailed?(error.localizedDescription)
                }
            }
        }

        isListening = true
        transcribedText = ""
    }

    func stopListening() {
        silenceTimer?.invalidate()
        silenceTimer = nil
        if !standbyRunning {
            audioEngine.stop()
            audioEngine.inputNode.removeTap(onBus: 0)
        }
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil
        isListening = false
        // Back to the iPhone mic so music and the answer sound in full quality
        if standbyRunning && onAirPodsMic {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.standbyRunning, self.onAirPodsMic, !self.isListening else { return }
                _ = self.moveStandby(toAirPods: false)
            }
        }
    }

    private func resetSilenceTimer() {
        silenceTimer?.invalidate()
        silenceTimer = Timer.scheduledTimer(withTimeInterval: pauseThreshold, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.handleSpeechPause() }
        }
    }

    private func handleSpeechPause() {
        let text = transcribedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        stopListening()
        onSpeechPause?(text)
    }

    private func handleFinalResult() {
        let text = transcribedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        stopListening()
        onSpeechPause?(text)
    }

    // MARK: - TTS

    func speak(_ text: String) {
        isSpeaking = true

        if let client = elevenLabsClient {
            speakWithElevenLabs(client, text: text)
        } else {
            speakWithApple(text)
        }
    }

    /// Always uses the built-in Apple voice (works with no internet, e.g. for "sin conexión" notices)
    func speakLocal(_ text: String) {
        isSpeaking = true
        speakWithApple(text)
    }

    func stopSpeaking() {
        AudioDataPlayer.shared.stop()
        appleSynthesizer.stopSpeaking(at: .immediate)
        isSpeaking = false
    }

    /// Play TTS audio from a remote URL (used in channel mode where server generates TTS)
    func playRemoteAudio(url: URL, completion: @escaping () -> Void) {
        isSpeaking = true
        Task {
            do {
                let (data, response) = try await URLSession.shared.data(from: url)
                guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                    print("[Speech] Remote audio fetch failed")
                    await MainActor.run { self.isSpeaking = false }
                    completion()
                    return
                }
                // Silenced (head shake) while the audio was downloading
                guard self.isSpeaking else { completion(); return }
                print("[Speech] Playing remote audio: \(data.count) bytes from \(url.lastPathComponent)")
                AudioDataPlayer.shared.play(data: data) { [weak self] in
                    Task { @MainActor in
                        self?.isSpeaking = false
                        print("[Speech] Remote audio playback finished")
                    }
                    completion()
                }
            } catch {
                print("[Speech] Remote audio error: \(error)")
                await MainActor.run { self.isSpeaking = false }
                completion()
            }
        }
    }

    private func speakWithElevenLabs(_ client: ElevenLabsTTSClient, text: String) {
        Task {
            do {
                let voiceName = ElevenLabsVoice.voice(for: elevenLabsVoiceId).name
                print("[Speech] ElevenLabs: synthesizing (voice: \(voiceName))...")
                let audioData = try await client.synthesize(text: text, voiceId: elevenLabsVoiceId)
                print("[Speech] ElevenLabs: received \(audioData.count) bytes, playing...")

                AudioDataPlayer.shared.play(data: audioData) { [weak self] in
                    Task { @MainActor in
                        self?.isSpeaking = false
                        self?.onSpeechFinished?()
                        print("[Speech] ElevenLabs playback finished")
                    }
                }
            } catch {
                print("[Speech] ElevenLabs error: \(error.localizedDescription)")
                print("[Speech] Falling back to Apple TTS...")
                speakWithApple(text)
            }
        }
    }

    private func speakWithApple(_ text: String) {
        let utterance = AVSpeechUtterance(string: text)
        let lang = AppLanguage.current
        utterance.voice = AVSpeechSynthesisVoice(language: SpeechManager.languageCode)
            ?? AVSpeechSynthesisVoice(language: lang == .en ? "en-US" : "es-ES")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate

        let voices = AVSpeechSynthesisVoice.speechVoices()
        if let premiumVoice = voices.first(where: {
            $0.language == SpeechManager.languageCode && $0.quality != .default
        }) ?? voices.first(where: {
            $0.language.hasPrefix(lang.rawValue) && $0.quality != .default
        }) {
            utterance.voice = premiumVoice
        }

        // Leave the recording (call quality) session before speaking
        AudioSessionManager.shared.configureForSpeaking()
        appleSynthesizer.speak(utterance)
    }

    func setPauseThreshold(_ threshold: TimeInterval) {
        pauseThreshold = threshold
    }
}

// MARK: - AVSpeechSynthesizerDelegate (Apple TTS fallback)

extension SpeechManager: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            self.isSpeaking = false
            self.onSpeechFinished?()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in self.isSpeaking = false }
    }
}
