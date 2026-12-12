import SwiftUI

@main
struct AirClaudeApp: App {
    var body: some Scene {
        WindowGroup {
            VoiceView().preferredColorScheme(.dark)
        }
    }
}

private let orange = Color(red: 217/255, green: 119/255, blue: 87/255)

struct VoiceView: View {
    @StateObject private var vm = VoiceViewModel()
    @State private var showSettings = false

    var body: some View {
        VStack(spacing: 20) {
            header
            TranscriptView(messages: vm.transcript)
                .frame(maxHeight: .infinity)
            if !vm.liveText.isEmpty && vm.state == .listening {
                Text(vm.liveText)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
            mainButton
            Text(hint)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.bottom, 8)
        }
        .padding(.horizontal)
        .background(Color.black.ignoresSafeArea())
        .sheet(isPresented: $showSettings) {
            VoiceSettingsView(config: $vm.config, language: $vm.language, gestures: vm.gestures,
                              isConnected: vm.isConnected, onConnect: vm.connect)
        }
        .task { vm.connect() }
    }

    private var header: some View {
        HStack {
            Circle().fill(statusColor).frame(width: 10, height: 10)
            Text(statusText).font(.subheadline).foregroundStyle(.secondary)
            Spacer()
            Text("AirClaude").font(.headline)
            Spacer()
            Button { showSettings = true } label: {
                Image(systemName: "gearshape").font(.title3)
            }
            .tint(orange)
        }
        .padding(.top, 8)
    }

    private var statusText: String {
        if !vm.networkAvailable { return L("No network", "Sin red") }
        return vm.isConnected ? vm.state.label : L("Connecting…", "Conectando…")
    }

    private var statusColor: Color {
        if !vm.networkAvailable { return .red }
        return vm.isConnected ? .green : .yellow
    }

    private var mainButton: some View {
        Button { vm.mainButton() } label: {
            ZStack {
                Circle()
                    .fill(buttonColor.opacity(0.18))
                    .frame(width: 150, height: 150)
                    .scaleEffect(vm.state == .listening ? 1.12 : 1)
                    .animation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true),
                               value: vm.state == .listening)
                Circle().fill(buttonColor).frame(width: 110, height: 110)
                Image(systemName: buttonIcon)
                    .font(.system(size: 40, weight: .semibold))
                    .foregroundStyle(.white)
            }
        }
        .buttonStyle(.plain)
    }

    private var buttonColor: Color {
        switch vm.state {
        case .listening: return .red
        case .thinking: return .purple
        case .speaking: return .blue
        default: return orange
        }
    }

    private var buttonIcon: String {
        switch vm.state {
        case .listening: return "waveform"
        case .thinking: return "ellipsis"
        case .speaking: return "stop.fill"
        default: return "mic.fill"
        }
    }

    private var hint: String {
        if vm.config.gestureActivation {
            let g = GestureManager.Gesture(rawValue: vm.config.gestureTrigger) ?? .next
            let press: String
            switch g {
            case .next: press = L("press the AirPods stem twice", "aprieta 2 veces la patilla de los AirPods")
            case .previous: press = L("press the AirPods stem three times", "aprieta 3 veces la patilla de los AirPods")
            case .playPause: press = L("press the AirPods stem once", "aprieta 1 vez la patilla de los AirPods")
            }
            return L("To talk, \(press) (or tap the button).\nDo it again to send, or just stop talking.",
                     "Para hablar, \(press) (o toca el botón).\nOtra vez para enviar, o cállate y se envía solo.")
        }
        return L("Say “Claude” followed by your question.", "Di «Claude» y tu pregunta.")
    }
}

struct VoiceSettingsView: View {
    @Binding var config: ClaudeConfig
    @Binding var language: AppLanguage
    @ObservedObject var gestures: GestureManager
    let isConnected: Bool
    let onConnect: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(L("Language", "Idioma"), selection: $language) {
                        ForEach(AppLanguage.allCases) { Text($0.name).tag($0) }
                    }
                } footer: {
                    Text(L("Used for speech recognition, the voice, and Claude's replies.",
                           "Se usa para reconocer tu voz, para la voz que lee y para las respuestas de Claude."))
                }

                Section {
                    TextField(L("Server (.ts.net or .local name)", "Servidor (nombre .ts.net o .local)"), text: $config.gatewayHost)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField(L("Port", "Puerto"), value: $config.gatewayPort, format: .number.grouping(.never))
                        .keyboardType(.numberPad)
                    SecureField(L("Channel token", "Token del canal"), text: $config.channelToken)
                    Button(isConnected ? L("Connected ✓ — reconnect", "Conectado ✓ — reconectar") : L("Connect", "Conectar")) { onConnect() }
                        .tint(orange)
                } header: { Text(L("Mac running Claude", "Mac con Claude")) } footer: {
                    Text(L("Use the values shown on your Mac by ./start.sh (or at http://localhost:18790). With Tailscale, use the Mac's .ts.net name so it also works on mobile data.",
                           "Usa los datos que muestra el Mac con ./start.sh (o en http://localhost:18790). Con Tailscale usa el nombre .ts.net del Mac para que funcione también con datos móviles."))
                }

                Section {
                    Picker(L("Activation", "Cómo activar"), selection: $config.gestureActivation) {
                        Text(L("AirPods gesture", "Gesto en los AirPods")).tag(true)
                        Text(L("Saying “Claude”", "Diciendo «Claude»")).tag(false)
                    }
                    if config.gestureActivation {
                        Picker(L("Gesture", "Gesto"), selection: $config.gestureTrigger) {
                            Text(L("Double press (next)", "Doble apretón (siguiente)")).tag("next")
                            Text(L("Triple press (previous)", "Triple apretón (anterior)")).tag("previous")
                            Text(L("Single press (play/pause)", "Un apretón (play/pausa)")).tag("playPause")
                        }
                        HStack {
                            Text(L("Last gesture detected", "Último gesto detectado"))
                            Spacer()
                            Text(gestures.lastGesture).foregroundStyle(orange)
                        }
                    }
                } header: { Text(L("Activation", "Activación")) } footer: {
                    Text(config.gestureActivation
                         ? L("High beep: listening. Low beep: sent. Between questions the mic is off (no orange dot). If another app is playing music, gestures go to that app until you pause it.",
                             "Pitido agudo: escuchando. Pitido grave: enviado. Entre preguntas el micrófono está apagado (sin punto naranja). Si suena música de otra app, los gestos van a esa app hasta que la pares.")
                         : L("The mic stays open waiting for “Claude” (orange dot, more battery).",
                             "El micrófono queda siempre abierto esperando «Claude» (punto naranja, más batería)."))
                }

                Section {
                    HStack {
                        Text(L("Pause before sending", "Pausa para enviar"))
                        Spacer()
                        Text(String(format: "%.1f s", config.speechPauseThreshold))
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $config.speechPauseThreshold, in: 0.8...3.0, step: 0.1)
                        .tint(orange)
                } header: { Text(L("Voice", "Voz")) } footer: {
                    Text(L("How much silence to wait before sending what you said. For a better voice: iPhone Settings → Accessibility → Spoken Content → Voices, and download an Enhanced or Premium voice.",
                           "Cuánto silencio espera antes de enviar lo que dijiste. Para una voz mejor: Ajustes del iPhone → Accesibilidad → Contenido leído → Voces → Español, y descarga una voz Mejorada o Premium."))
                }
            }
            .navigationTitle(L("Settings", "Ajustes"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Done", "Listo")) { dismiss() }.tint(orange)
                }
            }
        }
    }
}
