# 🎧 AirClaude

[English](README.md) · **Español**

**Habla con Claude Code desde tus AirPods.** Aprietas dos veces la patilla, hablas, y Claude (que corre en tu Mac, con acceso a tus archivos, tu navegador y tus herramientas) te responde al oído. Funciona con el iPhone bloqueado y en el bolsillo, por wifi o por datos móviles.

Es una versión solo de voz de [VisionClaude](https://github.com/mrdulasolutions/visionclaude): no usa cámara ni gafas, solo micrófono y voz.

```
AirPods ──► iPhone (app AirClaude) ──► Mac: canal AirClaude ──► Claude Code
   ▲                                                              │
   └────────────────────── respuesta en voz ◄─────────────────────┘
```

## Qué hace

- **Gesto en los AirPods para hablar:** doble apretón en la patilla. Lo puedes cambiar a triple o a uno, o activarlo diciendo «Claude …».
  - Pitido agudo: te está escuchando.
  - Pitido grave: lo ha enviado. Se envía solo cuando te callas, o al repetir el gesto.
- **También sin manos:** asiente dos veces para hablar, niega con la cabeza para callarlo o pregunta a Siri con el iPhone bloqueado. Mira [Formas de hablarle](#formas-de-hablarle-y-ajustes-de-audio).
- **Voz natural y gratis:** Kokoro funciona en tu Mac; elige la voz y el modelo de Claude (Haiku, Sonnet, Opus) desde la app.
- **Siempre conectado:** si cortas los datos y los vuelves a activar, se reconecta al instante.
  - Si preguntas sin red, guarda la pregunta y la envía en cuanto vuelve la conexión, durante un máximo de 15 minutos.
- **En segundo plano:** sigue funcionando con la pantalla apagada.
- **En inglés o en español:** la app viene en inglés; cámbiala a español en ⚙️ → Idioma. Claude responde en tu idioma, breve y para oír. El panel del Mac tiene un botón EN / ES.

## Qué necesitas

| | |
|---|---|
| Mac | macOS 14 o superior, con **Xcode** (gratis en la App Store) |
| Claude Code | Con tu cuenta de Claude (plan Pro o Max): [instalación](https://docs.claude.com/en/docs/claude-code/setup) |
| iPhone | iOS 17 o superior, y un cable para instalar la app |
| Auriculares | AirPods (cualquier modelo) o cualquier auricular Bluetooth con botones |
| Apple ID | Vale uno **gratuito** |
| Opcional | [Tailscale](https://tailscale.com) (gratis) para usarlo **fuera de casa** con datos móviles |

## Instalación (unos 15 minutos)

### 1. Descarga y prepara el Mac

```bash
git clone https://github.com/sleyeerz-byte/AirClaude.git
cd AirClaude
./setup.sh
```

`setup.sh` hace lo siguiente:
- Instala lo que falte (xcodegen y Bun, vía Homebrew).
- Prepara el servidor.
- Te pide tu **Team ID**, que está en Xcode → Settings → Accounts → tu Apple ID.
- Genera el proyecto de Xcode.

> ¿Sin Apple ID en Xcode? Abre Xcode → Settings → Accounts → **+** → Apple ID. Con una cuenta gratuita aparece como «Personal Team».

### 2. Instala la app en tu iPhone

1. `open ios/AirClaude.xcodeproj`
2. Conecta el iPhone por cable y desbloquéalo. Si pregunta, pulsa «Confiar».
3. En el iPhone, activa **Ajustes → Privacidad y seguridad → Modo de desarrollador**. El iPhone se reinicia.
4. En Xcode, arriba, elige tu iPhone y pulsa **▶**.
5. La primera vez el iPhone dirá «desarrollador no fiable». Ve a **Ajustes → General → VPN y gestión de dispositivos**, toca tu Apple ID y pulsa **Confiar**. Vuelve a pulsar ▶.

> Con un Apple ID gratuito la app **caduca a los 7 días**: conecta el iPhone y pulsa ▶ otra vez, en un minuto vuelve a funcionar. Con el Apple Developer Program (99 USD al año) dura un año y puedes usar TestFlight.

### 3. Arranca Claude en el Mac

```bash
./start.sh
```

Te muestra **Servidor, Puerto y Token**. Deja esa ventana abierta: es la sesión de Claude que te escucha. El Mac no se dormirá mientras esté abierta y enchufado.

La primera vez Claude Code te pide confirmar que quieres cargar el canal de desarrollo: acepta.

### 4. Conecta la app

> 💡 Con `./start.sh` abierto, entra en **http://localhost:18790** desde el Mac. Es el panel de AirClaude: muestra los tres datos con botones para copiarlos, si el iPhone está conectado, si Tailscale está activo, y las recomendaciones de uso.

En la app pulsa ⚙️, escribe **Servidor**, **Puerto** y **Token**, y pulsa **Conectar**. El punto debe ponerse verde.

Ahora aprieta dos veces la patilla de los AirPods, oirás el pitido agudo, y di por ejemplo: *«¿qué tengo pendiente hoy?»*.

## Usarlo fuera de casa (datos móviles)

En la misma wifi basta con el nombre `.local` del Mac. Para usarlo **desde cualquier sitio**:

1. Instala Tailscale en el Mac (`brew install --cask tailscale-app`) y en el iPhone (App Store). Inicia sesión **con la misma cuenta** en los dos.
2. Vuelve a ejecutar `./start.sh`: ahora muestra un servidor tipo `mi-mac.tu-red.ts.net`.
3. En la app, pon ese nombre como servidor.
4. En el iPhone, deja Tailscale activado (la opción «VPN On Demand» lo mantiene encendido).

El Mac tiene que estar **encendido, con internet y con `./start.sh` abierto**.

## Gestos de los AirPods

| Gesto (AirPods 4 / Pro) | Qué hace en AirClaude |
|---|---|
| 2 apretones | **Hablar** (por defecto). Repetir para enviar o para cortar la respuesta |
| 3 apretones | Opción alternativa (Ajustes → Gesto) |
| 1 apretón | Opción alternativa (pierdes play/pausa) |
| Mantener | Siri (no cambia) |

Si otra app está reproduciendo música, los gestos van a esa app hasta que la pausas. Es una regla de iOS. El botón grande de la pantalla hace siempre lo mismo que el gesto.

## Voces

Las respuestas de Claude se leen con **Kokoro**, una voz gratuita y de código abierto (Apache-2.0) que funciona en tu Mac en `127.0.0.1:18791`. Nada sale de tu Mac. Si Kokoro no está en marcha, el iPhone lee la respuesta con su propia voz.

Se prepara una vez (necesita [uv](https://docs.astral.sh/uv/)):

```bash
mkdir -p tts/models && cd tts/models
curl -LO https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.0/kokoro-v1.0.onnx
curl -LO https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.0/voices-v1.0.bin
```

A partir de ahí `./start.sh` la arranca sola (registro: `~/.claude/channels/airclaude/tts.log`). Los modelos (unos 350 MB) no están en este repositorio.

Elige la voz en la app (⚙️ → Voz; pulsa ▶ para oír una muestra) o en el panel del Mac:

| Voz | Idioma | |
|---|---|---|
| `em_alex` | español | masculina (por defecto) |
| `ef_dora` | español | femenina |
| `em_santa` | español | masculina, más grave |
| `am_michael` | inglés | masculina |
| `af_heart` | inglés | femenina |
| `iphone` | cualquiera | la voz del propio iPhone, sin Mac |

El **modelo de Claude** se elige en el mismo sitio: Haiku (el más rápido), Sonnet (por defecto) u Opus (el más listo). Al cambiarlo, Claude se reinicia en el Mac con `--continue` y la conversación sigue.

## Formas de hablarle y ajustes de audio

| Opción | Cómo funciona |
|---|---|
| Apretón en los AirPods | Doble apretón (o triple / uno) en la patilla. Campanita aguda: escucha. Grave: enviado |
| **Doble asentimiento** | Di «sí» con la cabeza dos veces con los AirPods puestos. Funciona con el iPhone bloqueado o dentro de otra app |
| **Negar con la cabeza** | Calla a Claude mientras habla, o cancela mientras escucha |
| Siri, desbloqueado | «Oye Siri, Hablar con Claude» abre la app y empieza a escuchar |
| Siri, bloqueado | «Oye Siri, Preguntar a Claude» pregunta y lee la respuesta sin desbloquear |
| Botón de la pantalla | Hace siempre lo mismo que el gesto |

**Modo bolsillo (doble asentimiento).** iOS no deja que una app encienda el micrófono desde segundo plano, así que con el asentimiento activado el iPhone deja su micrófono listo en espera y verás el punto naranja. No se graba ni se envía nada hasta que asientes. Para ahorrar batería se apaga solo tras 90 s sin el Mac (en un vuelo, por ejemplo), tras 30 s sin AirPods o en modo ahorro de batería; vuelve al abrir AirClaude.

**Cómo se comporta el audio:**

- **Micrófono de los AirPods al hablar:** en espera escucha con el micrófono del iPhone; al empezar a hablar pasa al de los AirPods, que te oye mucho mejor, y luego vuelve.
- **Música mientras Claude piensa:** tu música (Apple Music) se pausa mientras hablas, vuelve mientras Claude trabaja y se pausa otra vez solo para la respuesta.
- **Pausa para enviar** (⚙️ → Activación): cuánto tienes que callarte para que se envíe la pregunta. Súbela si te corta a mitad de frase.
- **Transcripción más lista:** el reconocimiento de voz recibe los nombres que probablemente dirás (Claude, Chrome, Gmail, YouTube…) y Claude sabe que lee una transcripción, así que «clavo» o «cloud» se entienden como Claude.
- **Webs:** cuando pides abrir, revisar o buscar una web, Claude lo hace siempre con la extensión **Claude in Chrome** en tu Chrome, y te avisa si no está conectada.

## Problemas frecuentes

| Problema | Solución |
|---|---|
| El punto se queda amarillo | Comprueba que `./start.sh` está abierto, que servidor, puerto y token son correctos, y que el iPhone y el Mac están en la misma wifi o con Tailscale activo |
| «unauthorized» | El token no coincide. Cópialo de nuevo desde `./start.sh` o desde http://localhost:18790 en el Mac |
| El gesto no hace nada | Mira «Último gesto detectado» en Ajustes. Si está vacío, pausa la música de otras apps y abre AirClaude una vez |
| La app no abre tras unos días | Caducó (Apple ID gratuito): conecta el iPhone y pulsa ▶ en Xcode |
| Claude contesta en la terminal pero no en el iPhone | Usa el `./start.sh` de esta carpeta: carga el canal y el permiso para responder |
| La voz suena robótica | iPhone → Ajustes → Accesibilidad → Contenido leído → Voces → Español → descarga una voz «Mejorada» o «Premium» |

## ⚠️ Seguridad: léelo

- Quien tenga tu **token** y llegue a tu Mac puede darle órdenes a tu Claude Code. Con eso tiene acceso a lo mismo que tu sesión: archivos, correo y lo que tengas conectado. **No compartas el token**, y no compartas tu Mac en Tailscale con otras personas.
- Si alguien más quiere usar AirClaude, que haga **su propia instalación** con su Mac y su cuenta.
- El token se guarda en `~/.claude/channels/airclaude/.channel-token`. Para cambiarlo, borra ese archivo y reinicia `./start.sh`.
- Este repositorio solo da permiso automático a la herramienta de **responder** (`.claude/settings.json`). Para todo lo demás, Claude te pedirá permiso en la terminal del Mac como siempre. Si vas a usarlo con el iPhone en el bolsillo, piensa bien qué permisos añades.

## Estructura

```
AirClaude/
├── setup.sh            Instalación (una vez)
├── start.sh            Arranca Claude con el canal (cada vez)
├── channel/            Servidor MCP (Bun) que une el iPhone con Claude Code
├── tts/                Voz Kokoro local (los modelos se descargan aparte)
└── ios/
    ├── project.yml     Proyecto (xcodegen)
    └── AirClaude/      App de iPhone (SwiftUI)
        ├── VoiceView.swift, VoiceViewModel.swift
        └── Shared/     Conexión, voz, gestos, cabeza, audio, Siri y el aspecto de cristal
```

## Créditos y licencia

Hecho por [@sleyeerz-byte](https://github.com/sleyeerz-byte). Basado en [VisionClaude](https://github.com/mrdulasolutions/visionclaude) de MR Dula Solutions. Licencia MIT (ver [LICENSE](LICENSE)).
