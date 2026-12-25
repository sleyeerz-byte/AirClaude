import Foundation
import Speech
import AVFoundation
import NaturalLanguage
import UIKit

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

    // STT: English and Spanish listen to the same audio at once; the clearer transcript wins,
    // so you can speak either language whatever the app language is.
    static var languageCode: String { AppLanguage.current.speechCode }
    /// Language of what you just said (set while listening, kept after it stops)
    @Published private(set) var detectedLanguage: AppLanguage = .current

    /// Call after changing AppLanguage.current (it only breaks ties now)
    func reloadLanguage() {
        if isListening { stopListening() }
    }
    private var lanes: [Lane] = []
    /// The requests the mic feeds, read from the audio thread
    private let feedLock = NSLock()
    nonisolated(unsafe) private var feeding: [AudioSink] = []
    private var audioEngine = AVAudioEngine()

    // TTS — ElevenLabs (direct REST, no package)
    private var elevenLabsClient: ElevenLabsTTSClient?
    private var elevenLabsVoiceId: String = "21m00Tcm4TlvDq8ikWAM" // Rachel default

    // Fallback TTS — Apple (if no ElevenLabs key)
    private let appleSynthesizer = AVSpeechSynthesizer()

    // Pause detection
    private var silenceTimer: Timer?
    private var pauseThreshold: TimeInterval = 2.2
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

    private var onAirPodsMic = false

    func startStandby() throws {
        stopListening()
        stopStandby()
        // Wait on the iPhone mic (its audio is thrown away): with the AirPods mic open, Bluetooth
        // drops everything you hear to call quality. The AirPods mic opens only for the gesture.
        try AudioSessionManager.shared.configureForStandby(airPods: false)
        keepAudio(false)
        try startStandbyEngine()
        onAirPodsMic = AudioSessionManager.shared.onBluetoothMic
        standbyRunning = true
        watchEngine()
    }

    /// iOS stops the engine when the route or format changes (AirPods connect, Siri, a call):
    /// build it again on the current mic, the recognizers keep listening
    private var engineObserver: NSObjectProtocol?
    private func watchEngine() {
        guard engineObserver == nil else { return }
        engineObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { [weak self] note in
            Task { @MainActor in
                guard let self, self.standbyRunning,
                      (note.object as? AVAudioEngine) === self.audioEngine else { return }
                print("[Speech] Audio changed (\(AudioSessionManager.shared.currentInputName)), restarting the mic")
                self.audioEngine.stop()
                self.audioEngine.inputNode.removeTap(onBus: 0)
                do { try self.startStandbyEngine() } catch { print("[Speech] Mic restart failed: \(error)") }
                self.onAirPodsMic = AudioSessionManager.shared.onBluetoothMic
            }
        }
    }

    /// Moves the running mic to another input without ever leaving the recording state
    /// (iOS lets a background app keep the mic, but not turn it on from scratch)
    private func moveStandby(toAirPods airPods: Bool) -> Bool {
        do {
            // The new engine starts before the old one stops, so recording never pauses
            let old = audioEngine
            keepAudio(false)
            do {
                defer { old.stop(); old.inputNode.removeTap(onBus: 0) }
                try AudioSessionManager.shared.configureForStandby(airPods: airPods)
                try startStandbyEngine()
            }
            keepAudio(airPods)   // only now, so no iPhone audio slips into what you say
            onAirPodsMic = airPods
            print("[Speech] Standby mic moved to \(AudioSessionManager.shared.currentInputName)")
            return true
        } catch {
            print("[Speech] Could not move standby mic (airPods=\(airPods)): \(error)")
            return false
        }
    }

    private var restWork: DispatchWorkItem?

    /// Opens the AirPods mic for a gesture and waits until its audio arrives (about a second),
    /// so the beep means "I can hear you now"
    func openAirPodsMic() async {
        restWork?.cancel()
        guard standbyRunning, !AudioSessionManager.shared.onBluetoothMic else { return }
        let t0 = Date()
        guard moveStandby(toAirPods: true) else { return }
        while Date().timeIntervalSince(t0) < 2.5 {
            if AudioSessionManager.shared.onBluetoothMic && audioEngine.isRunning && hasAudio { break }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        print("[Speech] AirPods mic open after \(String(format: "%.1f", Date().timeIntervalSince(t0))) s: \(AudioSessionManager.shared.onBluetoothMic)")
    }

    /// Back to the iPhone mic once you finish talking (after the chime): full sound quality again
    private func restMicSoon() {
        restWork?.cancel()
        guard standbyRunning, onAirPodsMic else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.standbyRunning, self.onAirPodsMic, !self.isListening else { return }
            _ = self.moveStandby(toAirPods: false)
        }
        restWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + GestureManager.chimeDuration + 0.3, execute: work)
    }

    private func keepAudio(_ on: Bool) {
        feedLock.lock(); keeping = on; recent = []; feedLock.unlock()
    }
    private var hasAudio: Bool { feedLock.lock(); defer { feedLock.unlock() }; return !recent.isEmpty }

    private func startStandbyEngine() throws {
        feedLock.lock(); recent = []; feedLock.unlock()
        audioEngine = AVAudioEngine()
        let input = audioEngine.inputNode
        let format = input.outputFormat(forBus: 0)
        micFormat = format
        print("[Speech] Standby mic: \(format.channelCount) ch, \(format.sampleRate) Hz")
        guard format.channelCount > 0 else {
            throw NSError(domain: "SpeechManager", code: -2,
                          userInfo: [NSLocalizedDescriptionKey: "Standby mic has no input"])
        }
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
            self?.feed(buffer)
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
            restWork?.cancel()
            // Normally open already (openAirPodsMic); a retry may find it back on the iPhone
            if !AudioSessionManager.shared.onBluetoothMic && !moveStandby(toAirPods: true) {
                throw Self.noAirPods
            }
            // Include what you say while the beep ends and recognition starts
            listenStart = Date().addingTimeInterval(-0.4)
            startRecognition()
            logLevels()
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
        guard AudioSessionManager.shared.onBluetoothMic else { throw Self.noAirPods }

        // Reset audio engine to pick up current route (iPhone mic vs Bluetooth)
        // A fresh engine every time: one created while the session was playback-only
        // (gesture idle, music) keeps a 0-channel input even after switching to the mic
        audioEngine = AVAudioEngine()

        let inputNode = audioEngine.inputNode
        // Use the node's ACTUAL output format — this adapts to whatever
        // audio route is active (iPhone mic = 48kHz, Bluetooth HFP = 16kHz)
        let recordingFormat = inputNode.outputFormat(forBus: 0)
        micFormat = recordingFormat

        // Guard against zero-channel format (happens during route transitions)
        print("[Speech] Input format: \(recordingFormat.channelCount) ch, \(recordingFormat.sampleRate) Hz")
        guard recordingFormat.channelCount > 0, recordingFormat.sampleRate > 0 else {
            throw NSError(domain: "SpeechManager", code: -1,
                         userInfo: [NSLocalizedDescriptionKey: L("The microphone isn't ready, try again", "El micrófono no está listo, inténtalo de nuevo")])
        }

        keepAudio(true)
        inputNode.installTap(onBus: 0, bufferSize: 4096, format: recordingFormat) { [weak self] buffer, _ in
            self?.feed(buffer)
        }

        feedLock.lock(); recent = []; feedLock.unlock()
        listenStart = Date()
        audioEngine.prepare()
        try audioEngine.start()
        startRecognition()
    }

    nonisolated private func feed(_ buffer: AVAudioPCMBuffer) {
        feedLock.lock(); let wanted = keeping; feedLock.unlock()
        guard wanted else { return }   // only waiting for a gesture: nothing is kept or analysed
        var peak: Float = 0
        if let data = buffer.floatChannelData?[0] {
            for i in 0..<Int(buffer.frameLength) { peak = max(peak, abs(data[i])) }
        }
        let copy = Self.copy(buffer)
        feedLock.lock()
        let requests = feeding
        loudest = max(loudest, peak)
        if let copy {
            recent.append((copy, Date()))
            if let first = recent.first, first.1.timeIntervalSinceNow < -Self.keepSeconds { recent.removeFirst() }
        }
        feedLock.unlock()
        for request in requests { request.take(buffer) }
    }

    /// The last few seconds of mic audio. A new recognition request starts with what you said
    /// just before it existed: right after the beep, and while a recognizer restarts
    nonisolated(unsafe) private var keeping = false
    nonisolated(unsafe) private var recent: [(AVAudioPCMBuffer, Date)] = []
    nonisolated private static let keepSeconds: TimeInterval = 3

    nonisolated private static func copy(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let out = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: buffer.frameLength),
              let src = buffer.floatChannelData, let dst = out.floatChannelData else { return nil }
        out.frameLength = buffer.frameLength
        for ch in 0..<Int(buffer.format.channelCount) {
            dst[ch].update(from: src[ch], count: Int(buffer.frameLength))
        }
        return out
    }

    /// Gives a new request the audio since `since`, then live audio, with no gap or repeat
    private func feed(_ sink: AudioSink, since: Date) {
        feedLock.lock()
        for (buffer, at) in recent where at >= since { sink.take(buffer) }
        feeding = lanes.compactMap(\.sink)
        feedLock.unlock()
    }

    /// Loudest sample since the last check (read and reset under feedLock)
    nonisolated(unsafe) private var loudest: Float = 0

    static let noAirPods = NSError(domain: "SpeechManager", code: -5,
        userInfo: [NSLocalizedDescriptionKey: L("Connect your AirPods", "Conecta tus AirPods")])

    /// While listening, logs how loud the mic is each second (0 = silence): shows at once
    /// whether sound reaches the recognizers
    private func logLevels() {
        feedLock.lock(); loudest = 0; feedLock.unlock()
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
            Task { @MainActor in
                guard let self, self.isListening else { timer.invalidate(); return }
                self.feedLock.lock(); let level = self.loudest; self.loudest = 0; self.feedLock.unlock()
                print(String(format: "[Speech] mic %@ level %.3f, engine %@", AudioSessionManager.shared.currentInputName,
                             level, self.audioEngine.isRunning ? "on" : "OFF"))
            }
        }
    }

    private var listenStart = Date.distantPast
    private var micFormat: AVAudioFormat?

    private func refreshFeeding() {
        let requests = lanes.compactMap(\.sink)
        feedLock.lock(); feeding = requests; feedLock.unlock()
    }

    private func startRecognition() {
        let home = AppLanguage.home
        let order = [home] + AppLanguage.allCases.filter { $0 != home }
        lanes = order.map(Lane.init).filter { $0.recognizer != nil }
        detectedLanguage = home
        transcribedText = ""
        isListening = true
        lanes.forEach(startLane)
    }

    /// iOS 26 SpeechAnalyzer: the dictation model of the keyboard, on the iPhone. Much more
    /// accurate than SFSpeechRecognizer, and silence doesn't stop it. Falls back to the old one
    /// when the language isn't downloaded yet (it downloads for next time).
    private static var analyzerBroken = false

    private func startLane(_ lane: Lane) {
        if #available(iOS 26, *), !Self.analyzerBroken, !lane.triedAnalyzer {
            lane.triedAnalyzer = true
            Task { @MainActor in
                do {
                    if try await self.startAnalyzerLane(lane) { return }
                } catch {
                    print("[Speech] \(lane.lang.rawValue) SpeechAnalyzer failed: \(error)")
                }
                guard self.isListening, self.lanes.contains(where: { $0 === lane }) else { return }
                self.startLane(lane)   // the old recognizer
            }
            return
        }
        startClassicLane(lane)
    }

    @available(iOS 26, *)
    private func startAnalyzerLane(_ lane: Lane) async throws -> Bool {
        guard let locale = await DictationTranscriber.supportedLocale(
            equivalentTo: Locale(identifier: lane.lang.speechCode)) else {
            print("[Speech] \(lane.lang.rawValue): no dictation model for \(lane.lang.speechCode)")
            return false
        }
        let transcriber = DictationTranscriber(locale: locale, contentHints: [.shortForm],
                                               transcriptionOptions: [.punctuation],
                                               reportingOptions: [.volatileResults, .frequentFinalization],
                                               attributeOptions: [])
        let status = await AssetInventory.status(forModules: [transcriber])
        if status != .installed {
            print("[Speech] \(locale.identifier) dictation model \(status), downloading for next time")
            Task.detached {
                if let request = try? await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                    try? await request.downloadAndInstall()
                }
            }
            return false
        }
        guard let micFormat = micFormat,
              let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber],
                                                                         considering: micFormat) else { return false }
        let (stream, input) = AsyncStream.makeStream(of: AnalyzerInput.self)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let context = AnalysisContext()
        context.contextualStrings[.general] = Self.hints(for: lane.lang)
        try? await analyzer.setContext(context)
        try await analyzer.prepareToAnalyze(in: format)
        guard isListening, lanes.contains(where: { $0 === lane }) else {
            input.finish(); await analyzer.cancelAndFinishNow(); return true
        }
        let sink = AnalyzerSink(to: format, input: input)
        lane.sink = sink
        lane.stop = { input.finish(); Task { await analyzer.cancelAndFinishNow() } }
        lane.results = Task { @MainActor [weak self, weak lane] in
            do {
                for try await result in transcriber.results {
                    guard let self, let lane else { return }
                    let text = String(result.text.characters).trimmingCharacters(in: .whitespaces)
                    if result.isFinal {
                        if !text.isEmpty { lane.committed = lane.committed.isEmpty ? text : lane.committed + " " + text }
                        lane.phrase = ""
                    } else {
                        lane.phrase = text
                    }
                    self.updateTranscript()
                }
            } catch {
                print("[Speech] \(lane?.lang.rawValue ?? "?") SpeechAnalyzer stopped: \(error)")
            }
        }
        try await analyzer.start(inputSequence: stream)
        feed(sink, since: listenStart)   // what you said while it was starting
        print("[Speech] \(lane.lang.rawValue) listening with SpeechAnalyzer (\(locale.identifier))")
        return true
    }

    private func startClassicLane(_ lane: Lane) {
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.taskHint = .dictation
        request.contextualStrings = Self.hints(for: lane.lang)
        let firstStart = lane.request == nil && lane.restarts == 0 && lane.committed.isEmpty && lane.phrase.isEmpty
        lane.request = request
        lane.sink = request
        lane.generation += 1
        let gen = lane.generation
        lane.task = lane.recognizer?.recognitionTask(with: request) { [weak self, weak lane] result, error in
            Task { @MainActor in
                guard let self, let lane, gen == lane.generation,
                      self.lanes.contains(where: { $0 === lane }) else { return }  // an older phrase
                if let result {
                    lane.phrase = result.bestTranscription.formattedString
                    self.updateTranscript()
                    // Apple sometimes closes a phrase at a short breath: keep it and listen on;
                    // the silence timer decides when you're done
                    if result.isFinal { lane.committed = lane.text; lane.phrase = ""; lane.fresh = true; self.startClassicLane(lane) }
                    return
                }
                guard error != nil, self.isListening else { return }
                lane.request = nil
                lane.sink = nil
                // One language stopped while the other goes on: give it another go, or the
                // survivor would win every time whatever you speak
                // ("No speech detected" comes after a few seconds of silence, e.g. while the
                // AirPods mic wakes up or you think: that's no reason to stop listening)
                if lane.restarts < 6, !self.lanes.allSatisfy({ $0.request == nil }) {
                    lane.restarts += 1
                    lane.committed = lane.text; lane.phrase = ""   // keep what it heard so far
                    print("[Speech] \(lane.lang.rawValue) recognizer stopped (\(error!.localizedDescription)), restarting")
                    self.startClassicLane(lane)
                    return
                }
                lane.dead = true
                self.refreshFeeding()
                guard self.lanes.allSatisfy(\.dead) else { return }  // the other language goes on
                if !self.transcribedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    // It stopped after you said something (e.g. "no speech detected"): send that
                    print("[Speech] Recognition ended (\(error!.localizedDescription)), sending what was heard")
                    self.handleSpeechPause()
                } else {
                    print("[Speech] Recognition stopped: \(error!.localizedDescription)")
                    self.stopListening()
                    self.onListeningFailed?(error!.localizedDescription)
                }
            }
        }
        // A restart after an error replays the last 1.5 s, so a word said meanwhile isn't lost;
        // after a finished phrase it starts clean (that audio is already transcribed)
        let since = firstStart ? listenStart
            : lane.fresh ? Date() : max(listenStart, Date().addingTimeInterval(-1.5))
        lane.fresh = false
        feed(request, since: since)
    }

    /// Spanish gets no English product names: "calendario" would turn into "Calendar"
    private static func hints(for lang: AppLanguage) -> [String] {
        lang == .es ? ["Claude", "Claude Code", "extensión de Claude", "Chrome", "Gmail", "Dropi",
                       "YouTube", "WhatsApp", "Instagram", "Spotify", "Shopify", "AirPods"]
            : hintWords + ["Dropi"]
    }

    /// Shows the transcript of the language that fits best. Your main language keeps it unless
    /// the other one is clearly better: a recognizer turns speech in the other language into
    /// look-alike words of its own ("Oye, aquí" → "Oy a key"), so close scores mean nothing.
    private func updateTranscript() {
        guard let home = lanes.first(where: { !$0.text.isEmpty && $0.lang == AppLanguage.home })
                ?? lanes.first(where: { !$0.text.isEmpty }) else { return }
        var best = home
        if home.lang == AppLanguage.home,
           let other = lanes.first(where: { $0 !== home && !$0.text.isEmpty }) {
            let (h, o) = (home.score, other.score)
            if o > h + 0.25 { best = other }
            if best.lang != detectedLanguage {
                print(String(format: "[Speech] %@ %.2f vs %@ %.2f → %@", home.lang.rawValue, h,
                             other.lang.rawValue, o, best.lang.rawValue))
            }
        }
        detectedLanguage = best.lang
        transcribedText = best.text
        resetSilenceTimer()
    }

    func stopListening() {
        silenceTimer?.invalidate()
        silenceTimer = nil
        if !standbyRunning {
            audioEngine.stop()
            audioEngine.inputNode.removeTap(onBus: 0)
        }
        for lane in lanes {
            lane.request?.endAudio(); lane.task?.cancel()
            lane.stop?(); lane.results?.cancel()
        }
        lanes = []
        refreshFeeding()
        isListening = false
        restMicSoon()
    }

    /// Words that mean the sentence isn't finished ("quiero que…", "and the…"): wait longer
    private static let unfinishedEndings: Set<String> = [
        "y", "e", "o", "u", "que", "de", "del", "la", "el", "los", "las", "un", "una", "en", "con", "por",
        "para", "pero", "porque", "como", "si", "a", "al", "mi", "tu", "su", "entonces", "pues", "o sea",
        "eh", "em", "mm", "mmm", "este", "bueno", "osea", "cuando", "donde", "and", "or", "the", "an",
        "to", "of", "in", "on", "for", "with", "but", "because", "so", "um", "uh", "like", "my", "your",
    ]

    private func resetSilenceTimer() {
        silenceTimer?.invalidate()
        let last = transcribedText.split(separator: " ").last.map {
            $0.lowercased().trimmingCharacters(in: .punctuationCharacters)
        } ?? ""
        let unfinished = Self.unfinishedEndings.contains(last)
        let wait = pauseThreshold + (unfinished ? 1.2 : 0)
        silenceTimer = Timer.scheduledTimer(withTimeInterval: wait, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.handleSpeechPause() }
        }
    }

    private func handleSpeechPause() {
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
        let lang = AppLanguage.of(text)
        utterance.voice = AVSpeechSynthesisVoice(language: lang.speechCode)
            ?? AVSpeechSynthesisVoice(language: lang == .en ? "en-US" : "es-ES")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate

        let voices = AVSpeechSynthesisVoice.speechVoices()
        if let premiumVoice = voices.first(where: {
            $0.language == lang.speechCode && $0.quality != .default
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

// MARK: - One recognizer per language

/// Recognition in one language. Both lanes hear the same audio; `score` says how much the
/// transcript looks like real words of that language (a Spanish recognizer turns English into
/// Spanish-looking nonsense, and the other way round).
@MainActor
private final class Lane {
    let lang: AppLanguage
    let recognizer: SFSpeechRecognizer?
    var request: SFSpeechAudioBufferRecognitionRequest?
    var task: SFSpeechRecognitionTask?
    var committed = ""
    var phrase = ""
    var generation = 0
    var restarts = 0
    var dead = false
    var fresh = false   // restarting after a finished phrase, not after an error
    var sink: AudioSink?            // where the mic audio goes
    var triedAnalyzer = false
    var stop: (() -> Void)?         // SpeechAnalyzer lane
    var results: Task<Void, Never>?

    init(_ lang: AppLanguage) {
        self.lang = lang
        recognizer = SFSpeechRecognizer(locale: Locale(identifier: lang.speechCode))
    }

    var text: String { committed.isEmpty ? phrase : phrase.isEmpty ? committed : committed + " " + phrase }

    var score: Double {
        let t = text
        let checker = UITextChecker()
        let dict = UITextChecker.availableLanguages.first { $0.hasPrefix(lang.rawValue) } ?? lang.rawValue
        let words = t.split(whereSeparator: { !$0.isLetter && $0 != "'" }).map(String.init)
        guard !words.isEmpty else { return 0 }
        let known = words.filter {
            checker.rangeOfMisspelledWord(in: $0, range: NSRange(location: 0, length: ($0 as NSString).length),
                                          startingAt: 0, wrap: false, language: dict).location == NSNotFound
        }.count
        return AppLanguage.probability(of: lang, in: t) * Double(known) / Double(words.count)
    }
}


/// Takes mic audio: an SFSpeech request or a SpeechAnalyzer input
protocol AudioSink: AnyObject { func take(_ buffer: AVAudioPCMBuffer) }

extension SFSpeechAudioBufferRecognitionRequest: AudioSink {
    func take(_ buffer: AVAudioPCMBuffer) { append(buffer) }
}

/// Converts mic audio to the format SpeechAnalyzer wants and passes it on
@available(iOS 26, *)
final class AnalyzerSink: AudioSink, @unchecked Sendable {
    private let format: AVAudioFormat
    private let input: AsyncStream<AnalyzerInput>.Continuation
    private var converter: AVAudioConverter?

    init(to format: AVAudioFormat, input: AsyncStream<AnalyzerInput>.Continuation) {
        self.format = format
        self.input = input
    }

    func take(_ buffer: AVAudioPCMBuffer) {
        if converter?.inputFormat != buffer.format {   // first buffer, or the mic changed
            converter = AVAudioConverter(from: buffer.format, to: format)
        }
        guard let converter else { return }
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return }
        var given = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if given { status.pointee = .noDataNow; return nil }
            given = true
            status.pointee = .haveData
            return buffer
        }
        if error == nil, out.frameLength > 0 { input.yield(AnalyzerInput(buffer: out)) }
    }
}
