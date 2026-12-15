import SwiftUI
import UIKit
import Speech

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
    @StateObject private var vm = VoiceViewModel.shared
    @State private var showSettings = false
    @State private var draft = ""
    @FocusState private var typing: Bool
    @ObservedObject private var mac = MacSettingsStore.shared

    var body: some View {
        ChatView(messages: vm.transcript, state: vm.state, liveText: vm.liveText) {
            emptyState
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                header
                if let banner = currentBanner { bannerView(banner) }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { composer }
        .background(AmbientBackground(state: vm.state))
        .preferredColorScheme(.dark)
        .animation(.smooth(duration: 0.28), value: vm.transcript.count)
        .animation(.smooth(duration: 0.28), value: vm.state)
        .sheet(isPresented: $showSettings) {
            VoiceSettingsView(config: $vm.config, language: $vm.language, gestures: vm.gestures,
                              isConnected: vm.isConnected, onConnect: vm.connect)
        }
        .task {
            await vm.requestPermissions()
            vm.connect()
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "airpods")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(orange)
                    .frame(width: 40, height: 40)
                    .liquidGlass(in: Circle(), tint: orange.opacity(0.25))
                Text("AirClaude").font(.headline)
                Spacer()
                if !vm.transcript.isEmpty {
                    Button { vm.clearChat() } label: {
                        Image(systemName: "square.and.pencil").font(.system(size: 17, weight: .semibold))
                            .frame(width: 40, height: 40)
                            .liquidGlass(in: Circle(), interactive: true)
                    }
                    .buttonStyle(PressableStyle())
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
                    .accessibilityLabel(L("New chat", "Nuevo chat"))
                }
                Button { showSettings = true } label: {
                    Image(systemName: "gearshape").font(.system(size: 17, weight: .semibold))
                        .frame(width: 40, height: 40)
                        .liquidGlass(in: Circle(), interactive: true)
                }
                .buttonStyle(PressableStyle())
                .accessibilityLabel(L("Settings", "Ajustes"))
            }
            .tint(orange)
            .padding(.horizontal, 14)
            .padding(.top, 8)

            // Status strip: link to the Mac + what Claude is doing
            HStack(spacing: 8) {
                StatusPill(icon: macIcon, text: macText, color: macColor, active: macBusy)
                StatusPill(icon: activityIcon, text: activityText, color: activityColor,
                           active: [.listening, .thinking, .speaking].contains(vm.state))
                StatusPill(icon: vm.airPodsConnected ? "airpodspro" : "airpodspro.chargingcase.wireless",
                           text: vm.airPodsConnected ? L("AirPods connected", "AirPods conectados")
                                                     : L("Connect AirPods", "Conecta tus AirPods"),
                           color: vm.airPodsConnected ? .green : .red)
                Spacer(minLength: 0)
                if mac.loaded {
                    Text(mac.modelInfo.name)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .liquidGlass(in: Capsule(), tint: mac.modelInfo.color.opacity(0.22))
                        .foregroundStyle(mac.modelInfo.color)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)
            .padding(.bottom, 4)
            .animation(.smooth(duration: 0.25), value: vm.state)
            .animation(.smooth(duration: 0.25), value: vm.isConnected)
            .animation(.smooth(duration: 0.25), value: vm.airPodsConnected)
        }
        .padding(.bottom, 8)
        .background(alignment: .top) {
            // Fade the chat out under the header instead of a hard line
            LinearGradient(colors: [.black.opacity(0.85), .black.opacity(0)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
        .task(id: vm.isConnected) { if vm.isConnected { await mac.load() } }
    }

    private var macBusy: Bool { vm.networkAvailable && !vm.isConnected && !vm.config.gatewayHost.isEmpty }
    private var macIcon: String {
        if !vm.networkAvailable { return "wifi.slash" }
        if mac.restarting { return "arrow.triangle.2.circlepath" }
        return vm.isConnected ? "desktopcomputer" : "desktopcomputer.trianglebadge.exclamationmark"
    }
    private var macText: String {
        if !vm.networkAvailable { return L("No network", "Sin red") }
        if vm.config.gatewayHost.isEmpty { return L("Mac not set", "Mac sin configurar") }
        if mac.restarting && !vm.isConnected { return L("Restarting…", "Reiniciando…") }
        return vm.isConnected ? L("Mac connected", "Mac conectado") : L("Connecting…", "Conectando…")
    }
    private var macColor: Color {
        if !vm.networkAvailable { return .red }
        return vm.isConnected ? .green : .yellow
    }

    private var activityIcon: String {
        switch vm.state {
        case .listening: return "waveform"
        case .thinking: return "sparkles"
        case .speaking: return "speaker.wave.2.fill"
        case .idle: return "checkmark.circle.fill"
        case .disconnected: return "moon.zzz.fill"
        }
    }
    private var activityText: String {
        switch vm.state {
        case .listening: return L("Listening", "Escuchando")
        case .thinking: return L("Claude is thinking", "Claude pensando")
        case .speaking: return L("Speaking", "Hablando")
        case .idle: return L("Ready", "Listo")
        case .disconnected: return L("Waiting", "En espera")
        }
    }
    private var activityColor: Color {
        switch vm.state {
        case .listening: return .blue
        case .thinking: return orange
        case .speaking: return .purple
        case .idle: return .green
        case .disconnected: return .gray
        }
    }

    // MARK: Banner (permissions, setup, errors)

    private enum Banner { case problem(VoiceViewModel.Problem), setup }

    private var currentBanner: Banner? {
        if let p = vm.problem { return .problem(p) }
        if vm.config.gatewayHost.isEmpty || vm.config.channelToken.isEmpty { return .setup }
        return nil
    }

    @ViewBuilder
    private func bannerView(_ banner: Banner) -> some View {
        let (text, button, action): (String, String?, () -> Void) = {
            switch banner {
            case .setup:
                return (L("Connect your Mac: enter the Server, Port and Token from ./start.sh.",
                          "Conecta tu Mac: pon el Servidor, Puerto y Token que muestra ./start.sh."),
                        L("Set up", "Configurar"), { showSettings = true })
            case .problem(let p):
                if p.action == .openAppSettings {
                    return (p.text, L("Open Settings", "Abrir Ajustes"), {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    })
                }
                return (p.text, nil, {})
            }
        }()
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.yellow)
            Text(text).font(.footnote).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let button {
                Button(button, action: action)
                    .font(.footnote.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .tint(orange)
            }
        }
        .padding(12)
        .liquidGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous), tint: .yellow.opacity(0.08))
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
        .transition(.opacity.combined(with: .offset(y: -8)))
    }

    // MARK: Empty chat

    private var emptyState: some View {
        VStack(spacing: 22) {
            Image(systemName: "airpods.gen3")
                .font(.system(size: 50))
                .foregroundStyle(orange)
                .frame(width: 104, height: 104)
                .liquidGlass(in: Circle(), tint: orange.opacity(0.18))
                .symbolEffect(.pulse, options: .repeat(2).speed(0.6))
            VStack(spacing: 6) {
                Text(L("Talk to Claude", "Habla con Claude")).font(.title2.bold())
                Text(L("Claude runs on your Mac and answers in your ear.",
                       "Claude corre en tu Mac y te responde al oído."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            VStack(alignment: .leading, spacing: 14) {
                tip("airpods", pressTip)
                tip("mic.fill", L("Or tap the microphone below, or type.",
                                  "O toca el micrófono de abajo, o escribe."))
                tip("music.note", L("With Apple Music playing, the same gesture works: the music pauses and comes back after the answer.",
                                    "Con Apple Music sonando funciona igual: la música se pausa y vuelve después de la respuesta."))
                tip("waveform", L("Hold an AirPod for Siri and say “Claude” (see Settings → Shortcuts).",
                                  "Mantén un AirPod para Siri y di «Claude» (mira Ajustes → Atajos)."))
            }
            .padding(16)
            .liquidGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .padding(.horizontal, 8)
    }

    private func tip(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(orange)
                .frame(width: 22)
            Text(text).font(.subheadline).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var pressTip: String {
        let g = GestureManager.Gesture(rawValue: vm.config.gestureTrigger) ?? .next
        guard vm.config.gestureActivation else {
            return L("Say “Claude” followed by your question.", "Di «Claude» y tu pregunta.")
        }
        switch g {
        case .next: return L("Press the AirPods stem twice, talk, and stop: it sends by itself.",
                             "Aprieta 2 veces la patilla, habla y calla: se envía solo.")
        case .previous: return L("Press the AirPods stem three times, then talk.",
                                 "Aprieta 3 veces la patilla y habla.")
        case .playPause: return L("Press the AirPods stem once, then talk.",
                                  "Aprieta 1 vez la patilla y habla.")
        }
    }

    // MARK: Composer (type or talk)

    private var composer: some View {
        VStack(spacing: 6) {
            HStack(alignment: .center, spacing: 10) {
                TextField(L("Message Claude…", "Escribe a Claude…"), text: $draft)
                    .focused($typing)
                    .submitLabel(.send)
                    .onSubmit(sendDraft)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 14)
                    .liquidGlass(in: Capsule(), interactive: true)
                    .disabled(vm.state == .thinking)

                if !draft.trimmingCharacters(in: .whitespaces).isEmpty {
                    Button(action: sendDraft) {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 50, height: 50)
                            .liquidGlass(in: Circle(), tint: orange, interactive: true)
                    }
                    .buttonStyle(PressableStyle())
                    .transition(.opacity.combined(with: .scale(scale: 0.85)))
                    .disabled(vm.state == .thinking)
                    .accessibilityLabel(L("Send", "Enviar"))
                } else {
                    MicButton(state: vm.state) {
                        typing = false
                        vm.mainButton()
                    }
                }
            }
            Text(composerHint)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .contentTransition(.opacity)
        }
        .animation(.smooth(duration: 0.2), value: draft.isEmpty)
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 6)
        .background(alignment: .bottom) {
            LinearGradient(colors: [.black.opacity(0), .black.opacity(0.85)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
    }

    private func sendDraft() {
        let text = draft
        draft = ""
        vm.sendTyped(text)
    }

    private var composerHint: String {
        switch vm.state {
        case .listening: return L("Listening — tap to send now, or just stop talking.",
                                  "Te escucho — toca para enviar ya, o simplemente calla.")
        case .thinking: return L("Claude is thinking…", "Claude está pensando…")
        case .speaking: return L("Tap ■ to stop the answer.", "Toca ■ para cortar la respuesta.")
        case .disconnected: return L("Not connected to your Mac yet.", "Aún sin conexión con el Mac.")
        case .idle: return L("Tap the mic or press the AirPods stem twice.",
                             "Toca el micrófono o aprieta 2 veces la patilla.")
        }
    }
}

/// Big round button: mic → listening (waveform) → thinking (spinner) → speaking (stop)
struct MicButton: View {
    let state: VoiceState
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                if state == .listening {
                    // Pulse driven by time, not a repeatForever animation (that one gets stuck)
                    TimelineView(.animation) { tl in
                        let t = tl.date.timeIntervalSinceReferenceDate
                        let s = 1 + 0.18 * (0.5 + 0.5 * sin(t * 5))
                        Circle().fill(color.opacity(0.3)).frame(width: 50, height: 50).scaleEffect(s)
                    }
                    .transition(.opacity)
                }
                Circle().fill(.clear).frame(width: 50, height: 50)
                    .liquidGlass(in: Circle(), tint: color, interactive: true)
                if state == .thinking {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: icon)
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(.white)
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .frame(width: 58, height: 58)
            .animation(.smooth(duration: 0.25), value: state)
        }
        .buttonStyle(PressableStyle(scale: 0.92))
        .disabled(state == .thinking)
        .sensoryFeedback(.impact(weight: .medium), trigger: state)
        .accessibilityLabel(label)
    }

    private var color: Color {
        switch state {
        case .listening: return .red
        case .thinking: return Color(white: 0.3)
        case .speaking: return .blue
        default: return Color(red: 217/255, green: 119/255, blue: 87/255)
        }
    }

    private var icon: String {
        switch state {
        case .listening: return "waveform"
        case .speaking: return "stop.fill"
        default: return "mic.fill"
        }
    }

    private var label: String {
        switch state {
        case .listening: return L("Send", "Enviar")
        case .speaking: return L("Stop", "Detener")
        case .thinking: return L("Thinking", "Pensando")
        default: return L("Talk", "Hablar")
        }
    }
}

struct VoiceSettingsView: View {
    @Binding var config: ClaudeConfig
    @Binding var language: AppLanguage
    @ObservedObject var gestures: GestureManager
    let isConnected: Bool
    let onConnect: () -> Void
    @ObservedObject private var mac = MacSettingsStore.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                // Your Mac: first, because nothing works without it
                Section {
                    NavigationLink {
                        ConnectionSettingsView(config: $config, isConnected: isConnected, onConnect: onConnect)
                    } label: {
                        MacCard(host: config.gatewayHost, isConnected: isConnected,
                                detail: mac.loaded ? "\(mac.modelInfo.name) · \(L("voice", "voz")) \(mac.voiceName)" : nil)
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }

                Section(L("Claude", "Claude")) {
                    NavigationLink { ModelPickerView() } label: {
                        SettingsRow(symbol: mac.modelInfo.icon, color: mac.modelInfo.color,
                                    title: L("Model", "Modelo"), value: mac.loaded ? mac.modelInfo.name : nil)
                    }
                    NavigationLink { VoicePickerView() } label: {
                        SettingsRow(symbol: "waveform", color: .pink,
                                    title: L("Voice", "Voz"), value: mac.loaded ? mac.voiceName : nil)
                    }
                    if !mac.loaded, let msg = mac.message {
                        Text(msg).font(.footnote).foregroundStyle(.secondary)
                    }
                }

                Section(L("How you talk", "Cómo hablas")) {
                    NavigationLink {
                        ActivationSettingsView(config: $config, gestures: gestures)
                    } label: {
                        SettingsRow(symbol: "hand.tap.fill", color: .blue, title: L("Activation", "Activación"),
                                    value: config.gestureActivation
                                        ? (config.nodActivation ? gestureName + " + " + L("nod", "asentir") : gestureName)
                                        : L("“Claude”", "«Claude»"))
                    }
                    if #available(iOS 26, *) {
                        NavigationLink { DictationSettingsView() } label: {
                            SettingsRow(symbol: "mic.badge.plus", color: .red, title: L("Dictation", "Dictado"))
                        }
                    }
                    NavigationLink { ShortcutsInfoView() } label: {
                        SettingsRow(symbol: "bolt.fill", color: .indigo, title: L("Siri & shortcuts", "Siri y atajos"))
                    }
                    Picker(selection: $language) {
                        ForEach(AppLanguage.allCases) { Text($0.name).tag($0) }
                    } label: {
                        SettingsRow(symbol: "globe", color: .teal, title: L("Language", "Idioma"))
                    }
                }

            }
            .navigationTitle(L("Settings", "Ajustes"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Done", "Listo")) { dismiss() }.tint(orange)
                }
            }
            .task { await mac.load() }
        }
        .tint(orange)
    }

    private var gestureName: String {
        switch config.gestureTrigger {
        case "previous": return L("Triple press", "Triple apretón")
        case "playPause": return L("Single press", "Un apretón")
        default: return L("Double press", "Doble apretón")
        }
    }
}

/// Big status card for the Mac, shown at the top of Settings
struct MacCard: View {
    let host: String
    let isConnected: Bool
    var detail: String? = nil

    private var color: Color { host.isEmpty ? .gray : (isConnected ? .green : .yellow) }
    private var title: String {
        host.isEmpty ? L("Set up your Mac", "Configura tu Mac")
                     : (isConnected ? L("Mac connected", "Mac conectado") : L("Connecting…", "Conectando…"))
    }
    private var shortHost: String {
        host.isEmpty ? L("Tap to add the server", "Toca para añadir el servidor")
                     : (host.components(separatedBy: ".").first ?? host)
    }

    var body: some View {
        HStack(spacing: 14) {
            ZStack(alignment: .bottomTrailing) {
                Image(systemName: "macbook")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 58, height: 58)
                    .background(LinearGradient(colors: [orange, orange.opacity(0.65)], startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                Circle().fill(color)
                    .frame(width: 16, height: 16)
                    .overlay(Circle().strokeBorder(Color(white: 0.11), lineWidth: 3))
                    .offset(x: 4, y: 4)
                    .symbolEffect(.pulse, isActive: !isConnected && !host.isEmpty)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.title3.bold()).foregroundStyle(.primary)
                Label(shortHost, systemImage: "network")
                    .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                if let detail {
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(LinearGradient(colors: [color.opacity(0.18), Color(white: 0.11)], startPoint: .topLeading, endPoint: .bottomTrailing))
        )
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(color.opacity(0.35), lineWidth: 1))
    }
}

struct ConnectionSettingsView: View {
    @Binding var config: ClaudeConfig
    let isConnected: Bool
    let onConnect: () -> Void
    @State private var showToken = false

    var body: some View {
        List {
            Section {
                VStack(spacing: 12) {
                    ZStack {
                        Circle().fill((isConnected ? Color.green : Color.yellow).opacity(0.15)).frame(width: 96, height: 96)
                        Image(systemName: isConnected ? "checkmark.circle.fill" : "antenna.radiowaves.left.and.right")
                            .font(.system(size: 42, weight: .semibold))
                            .foregroundStyle(isConnected ? Color.green : Color.yellow)
                            .symbolEffect(.pulse, isActive: !isConnected)
                    }
                    Text(isConnected ? L("Connected to your Mac", "Conectado a tu Mac") : L("Not connected", "Sin conexión"))
                        .font(.title3.bold())
                    Text(isConnected ? L("Claude is ready to answer you.", "Claude está listo para responderte.")
                                     : L("Check that ./start.sh is running on the Mac.", "Revisa que ./start.sh esté abierto en el Mac."))
                        .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button { onConnect() } label: {
                        Label(isConnected ? L("Reconnect", "Reconectar") : L("Connect", "Conectar"),
                              systemImage: "arrow.triangle.2.circlepath")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(orange, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 4)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }

            Section {
                field("network", .blue, L("Server", "Servidor")) {
                    TextField("macbook.tail….ts.net", text: $config.gatewayHost)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .keyboardType(.URL)
                }
                field("number", .teal, L("Port", "Puerto")) {
                    TextField("18790", value: $config.gatewayPort, format: .number.grouping(.never))
                        .keyboardType(.numberPad)
                }
                field("key.fill", .orange, "Token") {
                    HStack {
                        Group {
                            if showToken { TextField("••••", text: $config.channelToken) }
                            else { SecureField("••••", text: $config.channelToken) }
                        }
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button { showToken.toggle() } label: {
                            Image(systemName: showToken ? "eye.slash" : "eye").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            } header: { Text(L("Server details", "Datos del servidor")) }

            Section {
                tip("terminal", L("On the Mac run ./start.sh: it prints these three values.",
                                  "En el Mac ejecuta ./start.sh: muestra estos tres datos."))
                tip("safari", L("They are also at http://localhost:18790 on the Mac.",
                                "También están en http://localhost:18790 en el Mac."))
                tip("globe", L("With Tailscale use the Mac's .ts.net name so it works on mobile data too.",
                               "Con Tailscale usa el nombre .ts.net del Mac para que funcione también con datos móviles."))
            } header: { Text(L("Where to find them", "Dónde encontrarlos")) }
        }
        .navigationTitle(L("Your Mac", "Tu Mac"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func field<C: View>(_ icon: String, _ color: Color, _ title: String, @ViewBuilder _ content: () -> C) -> some View {
        HStack(spacing: 12) {
            SettingsIcon(symbol: icon, color: color)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                content()
            }
        }
        .padding(.vertical, 2)
    }

    private func tip(_ icon: String, _ text: String) -> some View {
        Label { Text(text).font(.subheadline) } icon: { Image(systemName: icon).foregroundStyle(orange) }
    }
}

struct ActivationSettingsView: View {
    @Binding var config: ClaudeConfig
    @ObservedObject var gestures: GestureManager
    @ObservedObject private var vm = VoiceViewModel.shared

    var body: some View {
        List {
            Section {
                Picker(L("Activation", "Cómo activar"), selection: $config.gestureActivation) {
                    Label(L("AirPods gesture", "Gesto en los AirPods"), systemImage: "airpods").tag(true)
                    Label(L("Saying “Claude”", "Diciendo «Claude»"), systemImage: "mic.fill").tag(false)
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } header: { Text(L("Start talking with", "Empezar a hablar con")) } footer: {
                Text(config.gestureActivation
                     ? L("High beep: listening. Low beep: sent. Between questions the mic is off. With Apple Music playing the gesture still works (it pauses the music and resumes it after).",
                         "Pitido agudo: escuchando. Pitido grave: enviado. Entre preguntas el micrófono está apagado. Con Apple Music sonando el gesto funciona igual (pausa la música y la reanuda después).")
                     : L("The mic stays open waiting for “Claude” (orange dot, more battery).",
                         "El micrófono queda siempre abierto esperando «Claude» (punto naranja, más batería)."))
            }

            if config.gestureActivation {
                Section(L("AirPods gesture", "Gesto de los AirPods")) {
                    Picker(L("Gesture", "Gesto"), selection: $config.gestureTrigger) {
                        Text(L("Double press", "Doble apretón")).tag("next")
                        Text(L("Triple press", "Triple apretón")).tag("previous")
                        Text(L("Single press", "Un apretón")).tag("playPause")
                    }
                    .pickerStyle(.segmented)
                    LabeledContent(L("Last gesture detected", "Último gesto detectado")) {
                        Text(gestures.lastGesture).foregroundStyle(orange)
                    }
                }
            }

            Section {
                Toggle(isOn: Binding(get: { config.nodActivation && config.gestureActivation },
                                     set: { vm.setNodActivation($0) })) {
                    HStack(spacing: 12) {
                        SettingsIcon(symbol: "figure.mind.and.body", color: .mint)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("Nod twice to talk", "Asentir dos veces para hablar"))
                            Text(nodStatusText).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .tint(.mint)
            } header: { Text(L("Head gesture", "Gesto con la cabeza")) } footer: {
                Text(L("Nod twice quickly (yes-yes) with your AirPods on: you hear the high beep and Claude listens through the iPhone mic. Works locked in your pocket or inside other apps: to allow that, iOS needs the mic kept on while waiting (orange dot; nothing is recorded or sent until you nod). Needs AirPods Pro, AirPods 3/4 or AirPods Max.",
                       "Asiente dos veces rápido (sí-sí) con los AirPods puestos: suena el pitido agudo y Claude te escucha por el micrófono del iPhone. Funciona bloqueado en el bolsillo o dentro de otras apps: para eso iOS exige dejar el micrófono encendido mientras espera (punto naranja; no se graba ni se envía nada hasta que asientes). Requiere AirPods Pro, AirPods 3/4 o AirPods Max."))
            }

            Section {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(L("Pause before sending", "Pausa para enviar"))
                        Spacer()
                        Text(String(format: "%.1f s", config.speechPauseThreshold))
                            .monospacedDigit().foregroundStyle(orange)
                    }
                    Slider(value: $config.speechPauseThreshold, in: 1.2...4.0, step: 0.1) {
                        Text("")
                    } minimumValueLabel: {
                        Image(systemName: "hare").foregroundStyle(.secondary)
                    } maximumValueLabel: {
                        Image(systemName: "tortoise").foregroundStyle(.secondary)
                    }
                }
            } header: { Text(L("When you stop talking", "Cuando dejas de hablar")) } footer: {
                Text(L("How much silence to wait before sending what you said. If you end on a word like \"and\" or \"the\", it waits a bit longer.",
                       "Cuánto silencio espera antes de enviar lo que dijiste. Si terminas en una palabra como «y», «que» o «pero», espera un poco más."))
            }
        }
        .navigationTitle(L("Activation", "Activación"))
    }

    private var nodStatusText: String {
        guard config.nodActivation && config.gestureActivation else { return L("Off", "Desactivado") }
        switch vm.nodStatus {
        case .active: return L("On · AirPods detected ✓", "Activo · AirPods detectados ✓")
        case .waitingForAirPods: return L("Waiting for AirPods…", "Esperando los AirPods…")
        case .unavailable: return L("These AirPods don't support it", "Estos AirPods no lo permiten")
        case .denied: return L("Allow Motion in iPhone Settings → AirClaude", "Permite Movimiento en Ajustes del iPhone → AirClaude")
        case .off: return L("Starting…", "Iniciando…")
        }
    }
}

struct ShortcutsInfoView: View {
    var body: some View {
        List {
            step("airpods", .blue,
                 L("Hold an AirPod for Siri", "Mantén un AirPod para Siri"),
                 L("iPhone Settings → your AirPods → Press and Hold AirPods: set one side to Siri and the other to Noise Control.",
                   "Ajustes del iPhone → tus AirPods → Mantener pulsados los AirPods: pon un lado en Siri y el otro en Control de ruido."))
            step("square.stack.3d.up.fill", .indigo,
                 L("Create a shortcut with a short name", "Crea un atajo con un nombre corto"),
                 L("In the Shortcuts app, make a shortcut that runs “Hablar con Claude” and name it with an easy word, like “Jarvis”.",
                   "En la app Atajos, crea un atajo que ejecute «Hablar con Claude» y ponle una palabra fácil, como «Jarvis»."))
            step("lock.iphone", .green,
                 L("iPhone locked in your pocket", "iPhone bloqueado en el bolsillo"),
                 L("Make the shortcut run “Preguntar a Claude” instead: Siri asks “What should I ask?”, sends it to your Mac and reads you the answer. No unlocking.",
                   "Haz que el atajo ejecute «Preguntar a Claude»: Siri te dice «¿Qué le pregunto?», se lo manda a tu Mac y te lee la respuesta. Sin desbloquear."))
            step("waveform", .pink,
                 L("“Hablar con Claude” (full voice chat)", "«Hablar con Claude» (charla con la voz natural)"),
                 L("Opens AirClaude and listens with its own voice. Needs the iPhone unlocked: iOS only lets apps use the mic on screen.",
                   "Abre AirClaude y escucha con su voz natural. Necesita el iPhone desbloqueado: iOS solo deja usar el micrófono a la app en pantalla."))
            step("button.horizontal.top.press", .orange,
                 L("Action button", "Botón de Acción"),
                 L("Settings → Action Button → Shortcut → “Hablar con Claude”.",
                   "Ajustes → Botón de Acción → Atajo → «Hablar con Claude»."))
        }
        .navigationTitle(L("Siri & shortcuts", "Siri y atajos"))
    }

    private func step(_ icon: String, _ color: Color, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            SettingsIcon(symbol: icon, color: color)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(text).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

/// Small coloured capsule for the header status strip
struct StatusPill: View {
    let icon: String
    let text: String
    let color: Color
    var active = false

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .bold))
                .symbolEffect(.pulse, isActive: active)
                .contentTransition(.symbolEffect(.replace))
            Text(text).font(.caption.weight(.medium)).lineLimit(1)
                .contentTransition(.opacity)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .liquidGlass(in: Capsule(), tint: color.opacity(active ? 0.3 : 0.14))
        .accessibilityElement(children: .combine)
    }
}


/// AirClaude hears you with the iPhone's own dictation model: without it it understands very little
@available(iOS 26, *)
struct DictationSettingsView: View {
    @State private var status: [AppLanguage: String] = [:]
    @State private var downloading = false

    var body: some View {
        List {
            Section {
                Text(L("AirClaude understands you with the iPhone's dictation model. It must be on, with Spanish and English downloaded, or it will barely catch what you say.",
                       "AirClaude te entiende con el modelo de dictado del iPhone. Tiene que estar activado y con español e inglés descargados, si no casi no te entiende."))
                    .font(.callout)
            }
            Section(L("On this iPhone", "En este iPhone")) {
                ForEach(AppLanguage.allCases) { lang in
                    HStack {
                        Text(lang.name)
                        Spacer()
                        Text(status[lang] ?? "…").foregroundStyle(status[lang] == ready ? .green : .secondary)
                    }
                }
                if status.values.contains(where: { $0 != ready }) {
                    Button(downloading ? L("Downloading…", "Descargando…") : L("Download what's missing", "Descargar lo que falta")) {
                        Task { await download() }
                    }
                    .disabled(downloading)
                }
            }
            Section(L("In the Settings app", "En la app Ajustes")) {
                Label(L("General › Keyboard › Enable Dictation", "General › Teclado › Activar dictado"), systemImage: "1.circle")
                Label(L("Keyboards: add Spanish and English", "Teclados: agrega español e inglés"), systemImage: "2.circle")
                Label(L("Settings › AirClaude › Speech Recognition on", "Ajustes › AirClaude › Reconocimiento de voz activado"), systemImage: "3.circle")
                Button(L("Open Settings", "Abrir Ajustes")) {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
            }
        }
        .navigationTitle(L("Dictation", "Dictado"))
        .task { await refresh() }
    }

    private var ready: String { L("Ready", "Listo") }

    private func transcriber(_ lang: AppLanguage) async -> DictationTranscriber? {
        guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: Locale(identifier: lang.speechCode)) else { return nil }
        return DictationTranscriber(locale: locale, preset: .progressiveShortDictation)
    }

    private func refresh() async {
        for lang in AppLanguage.allCases {
            guard let t = await transcriber(lang) else { status[lang] = L("Not available", "No disponible"); continue }
            switch await AssetInventory.status(forModules: [t]) {
            case .installed: status[lang] = ready
            case .downloading: status[lang] = L("Downloading", "Descargando")
            case .supported: status[lang] = L("Not downloaded", "Sin descargar")
            default: status[lang] = L("Not available", "No disponible")
            }
        }
    }

    private func download() async {
        downloading = true
        for lang in AppLanguage.allCases {
            if let t = await transcriber(lang),
               let request = try? await AssetInventory.assetInstallationRequest(supporting: [t]) {
                try? await request.downloadAndInstall()
            }
        }
        downloading = false
        await refresh()
    }
}
