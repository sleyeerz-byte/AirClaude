import SwiftUI
import AVFoundation

private let accent = Color(red: 217/255, green: 119/255, blue: 87/255)

/// Voice and Claude model, stored on the Mac (same settings as the dashboard).
/// GET/POST http://<mac>:<port>/config/settings, GET /config/preview?voice=… (WAV sample).
@MainActor
final class MacSettingsStore: NSObject, ObservableObject, AVAudioPlayerDelegate, AVSpeechSynthesizerDelegate {
    static let shared = MacSettingsStore()

    struct Voice: Decodable, Identifiable, Hashable { let id: String; let name: String; let lang: String }
    private struct Settings: Decodable {
        let model: String
        let voice: String
        let voices: [Voice]?
        let local_tts: Bool?
        let restarting: Bool?
        let nod: Bool?
    }

    struct Model: Identifiable {
        let id: String, name: String, note: String, icon: String, color: Color
    }
    static let models: [Model] = [
        Model(id: "haiku", name: "Haiku", note: L("Fastest answers, great for quick questions.",
                                                 "Respuestas más rápidas, ideal para preguntas cortas."),
              icon: "hare.fill", color: .green),
        Model(id: "sonnet", name: "Sonnet", note: L("Balanced speed and smarts. Recommended.",
                                                   "Equilibrio entre rapidez e inteligencia. Recomendado."),
              icon: "sparkles", color: accent),
        Model(id: "opus", name: "Opus", note: L("The smartest, for hard tasks. Slower.",
                                               "El más inteligente, para tareas difíciles. Más lento."),
              icon: "brain.head.profile", color: .purple),
    ]

    @Published var model = "sonnet"
    @Published var voice = "em_alex"
    @Published var voices: [Voice] = []
    @Published var localTTS = true
    @Published var loaded = false
    @Published var restarting = false
    @Published var message: String?
    @Published var previewing: String?   // voice id being loaded or played
    @Published var previewLoading = false

    private var config: ClaudeConfig { VoiceViewModel.shared.config }
    private var player: AVAudioPlayer?
    private let synth = AVSpeechSynthesizer()

    var modelInfo: Model { Self.models.first { $0.id == model } ?? Self.models[1] }
    var voiceName: String { voices.first { $0.id == voice }?.name ?? (voice == "iphone" ? "iPhone" : "—") }

    private func request(_ path: String, method: String = "GET", body: [String: Any]? = nil) -> URLRequest {
        var req = URLRequest(url: config.baseURL.appendingPathComponent(path))
        req.httpMethod = method
        req.timeoutInterval = 8
        req.setValue("Bearer \(config.channelToken)", forHTTPHeaderField: "Authorization")
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        return req
    }

    func load() async {
        guard !config.gatewayHost.isEmpty, !config.channelToken.isEmpty else {
            message = L("Connect to your Mac first.", "Primero conecta con tu Mac.")
            return
        }
        do {
            let (data, resp) = try await URLSession.shared.data(for: request("config/settings"))
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            let s = try JSONDecoder().decode(Settings.self, from: data)
            model = s.model
            voice = s.voice
            voices = s.voices ?? []
            localTTS = s.local_tts ?? true
            if let nod = s.nod { VoiceViewModel.shared.setNodActivation(nod, sync: false) }
            loaded = true
            restarting = false
            message = nil
        } catch {
            message = L("Couldn't load from the Mac. Restart ./start.sh there to enable this.",
                        "No se pudo cargar desde el Mac. Reinicia ./start.sh allí para activar esto.")
        }
    }

    func setModel(_ id: String) {
        guard id != model else { return }
        model = id
        save(["model": id])
    }

    func setVoice(_ id: String) {
        guard id != voice else { return }
        voice = id
        save(["voice": id])
    }

    func saveNod(_ on: Bool) {
        guard !config.channelToken.isEmpty else { return }
        Task { _ = try? await URLSession.shared.data(for: request("config/settings", method: "POST", body: ["nod": on])) }
    }

    private func save(_ change: [String: Any]) {
        Task {
            do {
                let (data, _) = try await URLSession.shared.data(for: request("config/settings", method: "POST", body: change))
                let s = try JSONDecoder().decode(Settings.self, from: data)
                restarting = s.restarting == true
                message = restarting
                    ? L("Restarting Claude with \(s.model.capitalized)… it reconnects in a few seconds.",
                        "Reiniciando Claude con \(s.model.capitalized)… se reconecta en unos segundos.")
                    : nil
            } catch {
                message = L("Couldn't save. Is the Mac connected?", "No se pudo guardar. ¿Está conectado el Mac?")
            }
        }
    }

    // MARK: Voice preview

    func togglePreview(_ v: Voice) {
        if previewing == v.id { stopPreview(); return }
        stopPreview()
        previewing = v.id
        AudioSessionManager.shared.configureForSpeaking()

        if v.id == "iphone" {
            let lang = VoiceViewModel.shared.language == .es ? "es-ES" : "en-US"
            let u = AVSpeechUtterance(string: L("Hi, I'm the iPhone voice. I work even without a connection.",
                                                "Hola, soy la voz del iPhone. Funciono incluso sin conexión."))
            u.voice = AVSpeechSynthesisVoice(language: lang)
            synth.delegate = self
            synth.speak(u)
            return
        }
        previewLoading = true
        var req = request("config/preview")
        req.url = URL(string: req.url!.absoluteString + "?voice=\(v.id)")
        req.timeoutInterval = 30
        Task {
            defer { previewLoading = false }
            do {
                let (data, resp) = try await URLSession.shared.data(for: req)
                guard (resp as? HTTPURLResponse)?.statusCode == 200, previewing == v.id else {
                    if previewing == v.id {
                        previewing = nil
                        message = L("The natural voice isn't running on the Mac: restart ./start.sh.",
                                    "La voz natural no está corriendo en el Mac: reinicia ./start.sh.")
                    }
                    return
                }
                player = try AVAudioPlayer(data: data)
                player?.delegate = self
                player?.play()
            } catch {
                if previewing == v.id { previewing = nil }
            }
        }
    }

    func stopPreview() {
        player?.stop()
        player = nil
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
        previewing = nil
        previewLoading = false
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.previewing = nil }
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.previewing = nil }
    }
}

// MARK: - Shared look

/// Coloured rounded-square icon, like the iOS Settings app
struct SettingsIcon: View {
    let symbol: String
    let color: Color
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 30, height: 30)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

struct SettingsRow: View {
    let symbol: String
    let color: Color
    let title: String
    var value: String? = nil
    var body: some View {
        HStack(spacing: 12) {
            SettingsIcon(symbol: symbol, color: color)
            Text(title)
            Spacer()
            if let value { Text(value).foregroundStyle(.secondary).lineLimit(1) }
        }
    }
}

// MARK: - Model picker

struct ModelPickerView: View {
    @ObservedObject var store = MacSettingsStore.shared

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                ForEach(MacSettingsStore.models) { m in
                    Button { store.setModel(m.id) } label: {
                        HStack(spacing: 14) {
                            Image(systemName: m.icon)
                                .font(.system(size: 22, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 52, height: 52)
                                .background(m.color.gradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(m.name).font(.headline)
                                    if m.id == "sonnet" {
                                        Text(L("Default", "Predeterminado"))
                                            .font(.caption2.weight(.semibold))
                                            .padding(.horizontal, 6).padding(.vertical, 2)
                                            .background(accent.opacity(0.2), in: Capsule())
                                            .foregroundStyle(accent)
                                    }
                                }
                                Text(m.note).font(.subheadline).foregroundStyle(.secondary)
                                    .multilineTextAlignment(.leading)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: store.model == m.id ? "checkmark.circle.fill" : "circle")
                                .font(.title2)
                                .foregroundStyle(store.model == m.id ? m.color : Color(white: 0.3))
                        }
                        .padding(14)
                        .background(Color(white: 0.11), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(store.model == m.id ? m.color.opacity(0.8) : .clear, lineWidth: 1.5))
                    }
                    .buttonStyle(.plain)
                }
                if let msg = store.message {
                    Label(msg, systemImage: store.restarting ? "arrow.triangle.2.circlepath" : "info.circle")
                        .font(.footnote).foregroundStyle(.secondary).padding(.top, 4)
                }
                Text(L("Changing the model restarts Claude on your Mac (a few seconds). The conversation is kept.",
                       "Cambiar el modelo reinicia Claude en tu Mac (unos segundos). La conversación se mantiene."))
                    .font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
            }
            .padding()
        }
        .background(Color.black)
        .navigationTitle(L("Claude model", "Modelo de Claude"))
        .sensoryFeedback(.selection, trigger: store.model)
    }
}

// MARK: - Voice picker with previews

struct VoicePickerView: View {
    @ObservedObject var store = MacSettingsStore.shared

    private var groups: [(title: String, voices: [MacSettingsStore.Voice])] {
        [
            (L("Spanish · natural", "Español · natural"), store.voices.filter { $0.lang == "es" }),
            (L("English · natural", "Inglés · natural"), store.voices.filter { $0.lang == "en" }),
            (L("Built in", "Del iPhone"), store.voices.filter { $0.id == "iphone" }),
        ].filter { !$0.voices.isEmpty }
    }

    var body: some View {
        List {
            if !store.localTTS {
                Label(L("The natural voices run on your Mac and it isn't running: restart ./start.sh.",
                        "Las voces naturales corren en tu Mac y no está activa: reinicia ./start.sh."),
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote).foregroundStyle(.yellow)
            }
            ForEach(groups, id: \.title) { group in
                Section(group.title) {
                    ForEach(group.voices) { v in row(v) }
                }
            }
            Section {
            } footer: {
                Text(L("Tap ▶︎ to hear a voice, tap the row to choose it. Natural voices are generated on your Mac with Kokoro (free, open source).",
                       "Toca ▶︎ para escuchar una voz y toca la fila para elegirla. Las voces naturales se generan en tu Mac con Kokoro (gratis, de código abierto)."))
            }
        }
        .navigationTitle(L("Voice", "Voz"))
        .onDisappear { store.stopPreview() }
        .sensoryFeedback(.selection, trigger: store.voice)
    }

    private func info(_ v: MacSettingsStore.Voice) -> (String, Color) {
        switch v.id {
        case "em_alex": return (L("Male · warm", "Hombre · cálida"), .orange)
        case "ef_dora": return (L("Female · clear", "Mujer · clara"), .pink)
        case "em_santa": return (L("Male · deep", "Hombre · grave"), .brown)
        case "am_michael": return (L("Male", "Hombre"), .blue)
        case "af_heart": return (L("Female", "Mujer"), .purple)
        case "iphone": return (L("Robotic · works offline", "Robótica · funciona sin red"), .gray)
        default: return ("", .teal)
        }
    }

    private func row(_ v: MacSettingsStore.Voice) -> some View {
        let (subtitle, color) = info(v)
        let playing = store.previewing == v.id
        return HStack(spacing: 12) {
            Text(String(v.name.prefix(1)))
                .font(.headline).foregroundStyle(.white)
                .frame(width: 38, height: 38)
                .background(color.gradient, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(v.name).font(.body.weight(.medium))
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button { store.togglePreview(v) } label: {
                ZStack {
                    Circle().fill(playing ? accent : Color(white: 0.2)).frame(width: 34, height: 34)
                    if playing && store.previewLoading {
                        ProgressView().tint(.white).scaleEffect(0.7)
                    } else {
                        Image(systemName: playing ? "stop.fill" : "play.fill")
                            .font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                            .symbolEffect(.pulse, isActive: playing)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("Preview \(v.name)", "Escuchar \(v.name)"))
            Image(systemName: store.voice == v.id ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(store.voice == v.id ? accent : Color(white: 0.3))
        }
        .contentShape(Rectangle())
        .onTapGesture { store.setVoice(v.id) }
    }
}
