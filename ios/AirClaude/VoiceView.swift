import SwiftUI

@main
struct AirClaudeApp: App {
    var body: some Scene {
        WindowGroup {
            VoiceView().preferredColorScheme(.dark)
        }
    }
}

private let orange = Color(red: 232/255, green: 123/255, blue: 53/255)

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
            VoiceSettingsView(config: $vm.config, gestures: vm.gestures,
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
        if !vm.networkAvailable { return "Sin red" }
        return vm.isConnected ? vm.state.rawValue : "Conectando…"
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
            let airpods: String
            switch g {
            case .next: airpods = "aprieta 2 veces la patilla"
            case .previous: airpods = "aprieta 3 veces la patilla"
            case .playPause: airpods = "aprieta 1 vez la patilla"
            }
            return "Para hablar \(airpods) de los AirPods (o toca el botón).\nOtra vez para enviar, o cállate y se envía solo."
        }
        return "Di «Claude» y tu pregunta."
    }
}

struct VoiceSettingsView: View {
    @Binding var config: ClaudeConfig
    @ObservedObject var gestures: GestureManager
    let isConnected: Bool
    let onConnect: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Servidor (nombre .ts.net o .local)", text: $config.gatewayHost)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Puerto", value: $config.gatewayPort, format: .number.grouping(.never))
                        .keyboardType(.numberPad)
                    SecureField("Token del canal", text: $config.channelToken)
                    Button(isConnected ? "Conectado ✓ — reconectar" : "Conectar") { onConnect() }
                        .tint(orange)
                } header: { Text("Mac con Claude") } footer: {
                    Text("Los datos que muestra el Mac al ejecutar ./start.sh. Con Tailscale usa el nombre .ts.net del Mac para que funcione también con datos móviles.")
                }

                Section {
                    Picker("Cómo activar", selection: $config.gestureActivation) {
                        Text("Gesto en los AirPods").tag(true)
                        Text("Diciendo «Claude»").tag(false)
                    }
                    if config.gestureActivation {
                        Picker("Gesto", selection: $config.gestureTrigger) {
                            Text("Doble apretón (siguiente)").tag("next")
                            Text("Triple apretón (anterior)").tag("previous")
                            Text("Un apretón (play/pausa)").tag("playPause")
                        }
                        HStack {
                            Text("Último gesto detectado")
                            Spacer()
                            Text(gestures.lastGesture).foregroundStyle(orange)
                        }
                    }
                } header: { Text("Activación") } footer: {
                    Text(config.gestureActivation
                         ? "Pitido agudo: escuchando. Pitido grave: enviado. Entre preguntas el micrófono está apagado (sin punto naranja). Si suena música de otra app, los gestos van a esa app hasta que la pares."
                         : "El micrófono queda siempre abierto esperando «Claude» (punto naranja, más batería).")
                }

                Section {
                    HStack {
                        Text("Pausa para enviar")
                        Spacer()
                        Text(String(format: "%.1f s", config.speechPauseThreshold))
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $config.speechPauseThreshold, in: 0.8...3.0, step: 0.1)
                        .tint(orange)
                } header: { Text("Voz") } footer: {
                    Text("Cuánto silencio espera antes de enviar lo que dijiste. Para la voz premium en español: Ajustes del iPhone → Accesibilidad → Contenido leído → Voces → Español.")
                }
            }
            .navigationTitle("Ajustes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Listo") { dismiss() }.tint(orange)
                }
            }
        }
    }
}
