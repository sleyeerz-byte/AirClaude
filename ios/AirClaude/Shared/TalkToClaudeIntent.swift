import AppIntents

/// "Hablar con Claude": start listening from Siri, a Shortcut or the Action button.
/// Useful while music plays, because then the AirPods gesture goes to the music app.
struct TalkToClaudeIntent: AppIntent {
    static var title: LocalizedStringResource = "Hablar con Claude"
    static var description = IntentDescription("AirClaude empieza a escucharte para preguntarle algo a Claude.")
    static var openAppWhenRun = true   // iOS only lets an app turn on the mic in the foreground

    @MainActor
    func perform() async throws -> some IntentResult {
        VoiceViewModel.shared.talkFromShortcut()
        return .result()
    }
}

/// "Preguntar a Claude": Siri listens and reads the answer itself, so it works
/// with the iPhone locked in your pocket (the app never needs the screen or the mic).
struct AskClaudeIntent: AppIntent {
    static var title: LocalizedStringResource = "Preguntar a Claude"
    static var description = IntentDescription("Siri te escucha, se lo pregunta a Claude en tu Mac y te lee la respuesta. Funciona con el iPhone bloqueado.")
    static var openAppWhenRun = false
    static var authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @Parameter(title: "Pregunta", requestValueDialog: IntentDialog("¿Qué le pregunto?"))
    var question: String

    private struct Answer: Decodable { let text: String?; let pending: Bool? }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let config = ClaudeConfig.load()
        guard !config.gatewayHost.isEmpty, !config.channelToken.isEmpty else {
            return .result(dialog: "Primero conecta AirClaude con tu Mac.")
        }
        let lang = AppLanguage.current == .en ? "en" : "es"
        var req = URLRequest(url: config.baseURL.appendingPathComponent("ask"))
        req.httpMethod = "POST"
        req.timeoutInterval = 60
        req.setValue("Bearer \(config.channelToken)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["text": question, "lang": lang, "wait": 50])
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else {
                return .result(dialog: "Tu Mac no respondió. Revisa que AirClaude esté abierto allí.")
            }
            let a = try JSONDecoder().decode(Answer.self, from: data)
            if let text = a.text, !text.isEmpty {
                return .result(dialog: IntentDialog(stringLiteral: text))
            }
            return .result(dialog: "Claude sigue pensando. Abre AirClaude para ver la respuesta cuando llegue.")
        } catch {
            return .result(dialog: "No pude hablar con tu Mac. ¿Está encendido y conectado?")
        }
    }
}

struct AirClaudeShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: TalkToClaudeIntent(),
            phrases: [
                "Talk to \(.applicationName)",
                "Ask \(.applicationName)",
                "Hablar con \(.applicationName)",
            ],
            shortTitle: "Hablar con Claude",
            systemImageName: "waveform"
        )
        AppShortcut(
            intent: AskClaudeIntent(),
            phrases: [
                "Preguntar a \(.applicationName)",
                "Pregúntale a \(.applicationName)",
                "Ask \(.applicationName) something",
            ],
            shortTitle: "Preguntar a Claude",
            systemImageName: "lock.iphone"
        )
    }
}
