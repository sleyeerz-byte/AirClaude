# 🎧 AirClaude

[English](README.md) · **Español**

**Habla con Claude Code desde tus AirPods.** Aprietas dos veces la patilla, hablas, y Claude (que corre en tu Mac o en tu PC con Windows, con acceso a tus archivos, tu navegador y tus herramientas) te responde al oído. Funciona con el iPhone bloqueado y en el bolsillo, por wifi o por datos móviles.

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
- **Capturas como en WhatsApp:** pídele «entra a … y mándame una captura» y Claude lo abre en tu navegador, hace la captura y la imagen aparece en el chat. Tócala para ampliarla, compartirla o guardarla en Fotos.
- **Tokens por respuesta:** debajo de cada mensaje de Claude ves cuántos tokens gastó esa respuesta (⚡ 2.3k tokens).
- **En inglés o en español, cuando quieras:** escucha en los dos a la vez y Claude responde en el idioma en que hablaste, con una voz de ese idioma. ⚙️ → Idioma solo cambia los textos de la app (y decide si no está claro). El panel del Mac tiene un botón EN / ES.
- **Gasta pocos tokens:** `start.sh` abre Claude en modo ligero, solo con AirClaude y Claude in Chrome: unos 23k tokens por llamada en vez de ~70k con todos tus plugins, skills y conectores. Los ruidos como «eh…» no se envían. `AIRCLAUDE_FULL=1 ./start.sh` lo carga todo; `AIRCLAUDE_EFFORT=medium` hace que piense más.
- **Te avisa de que te escuchó:** si la respuesta va a tardar, Claude dice primero algo como «dame un segundo y reviso tu calendario», y luego contesta.
- **Sonido normal mientras espera:** el micrófono de los AirPods solo se abre cuando asientes; hasta entonces el audio de otras apps no se oye tapado. Con el gesto de cabeza activado, el micrófono del iPhone queda encendido (punto naranja), porque iOS no deja que una app lo encienda en segundo plano; ese audio se descarta.
- **Conectores dormidos:** tus conectores de claude.ai (Calendar, Gmail, Dropi, Shopify…) no gastan nada hasta que pides uno. «¿Qué tengo mañana?» despierta Calendar en un Claude aparte que solo ve ese conector (~15 s la primera vez, ~7 s las siguientes); tras 10 minutos sin preguntarle, vuelve a dormirse. Solo puede leer; para crear, enviar o borrar te pregunta antes. `AIRCLAUDE_CONNECTOR_MODEL` elige su modelo (haiku por defecto).
- **Cambia de modelo con la voz:** «cambia a Opus y entra al calendario» hace el pedido en un Claude aparte con Opus, con Chrome y tus conectores (solo lectura salvo que confirmes). Claude no se reinicia, así que nada se queda esperándote en el Mac. Ese Claude solo ve lo que le pides desde ese momento, no la conversación anterior; durante 10 minutos puedes seguir preguntándole, y «vuelve a Sonnet» regresa a lo normal. Cambiar el modelo en los ajustes de la app sí reinicia Claude, y su advertencia de canales de desarrollo necesita un Enter en el Mac.

## Qué necesitas

| | |
|---|---|
| Ordenador | Un **Mac** (macOS 14+, con Xcode) **o un PC con Windows 10/11** (mira [Windows](#windows-pc-en-vez-de-mac)) |
| Claude Code | Con tu cuenta de Claude (plan Pro o Max): [instalación](https://docs.claude.com/en/docs/claude-code/setup) |
| iPhone | iOS 17 o superior, y un cable para instalar la app |
| Auriculares | AirPods (cualquier modelo) o cualquier auricular Bluetooth con botones. **Obligatorios**: la app solo escucha por su micrófono |
| Dictado | **Importante.** iPhone → Ajustes → General → Teclado → **Activar dictado**, con los teclados de español y/o inglés añadidos. En iOS 26 AirClaude te escucha con ese modelo de dictado; sin él casi no te entiende. AirClaude → ⚙️ → **Dictado** muestra si está listo y descarga lo que falte |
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

## Windows (PC en vez de Mac)

AirClaude también funciona en un PC con Windows 10/11. En Windows corren Claude Code, el canal, la voz Kokoro y las capturas. La app del iPhone se compila e instala **sin Mac ni Xcode**, con [xtool](https://github.com/xtool-org/xtool) dentro de WSL (Linux dentro de Windows).

![Instalación en Windows: Windows corre Claude cada día, WSL solo sirve para instalar la app](docs/img/windows-setup.svg)

### W1. Prepara Windows (una vez)

1. Instala [Git para Windows](https://git-scm.com/download/win) si no lo tienes. Luego abre **Terminal** (o PowerShell) y ejecuta:
   ```powershell
   git clone https://github.com/sleyeerz-byte/AirClaude.git
   cd AirClaude
   .\setup.cmd
   ```
   También puedes hacer doble clic en `setup.cmd` desde el Explorador. Instala lo que falte ([Bun](https://bun.sh), [uv](https://docs.astral.sh/uv/), [Claude Code](https://docs.claude.com/en/docs/claude-code/setup)), prepara el canal, te ofrece descargar la voz Kokoro (~340 MB) y abre el puerto 18790 en el firewall si lo ejecutas como administrador.
2. Ejecuta `claude` una vez para iniciar sesión con tu cuenta de Claude.
3. La primera vez que arranca el servidor, Windows pregunta por **bun**. Marca **Redes privadas** y pulsa **Permitir acceso**. Sin esto el iPhone no se puede conectar.

   ![Aviso del Firewall de Windows Defender: marca Redes privadas y pulsa Permitir acceso](docs/img/windows-firewall.svg)

### W2. Instala la app del iPhone con xtool (sin Mac)

xtool compila apps de iOS en Linux; en Windows funciona dentro de **WSL**. Se hace una vez, y otra vez cada 7 días si usas un Apple ID gratis.

1. **WSL con Ubuntu.** En PowerShell **como administrador** ejecuta esto y reinicia el PC. Ubuntu te pedirá crear un usuario y contraseña de Linux. [Guía de Microsoft](https://learn.microsoft.com/es-es/windows/wsl/install)
   ```powershell
   wsl --install -d Ubuntu
   ```
2. **USB hacia WSL (usbipd).** Instala [usbipd-win](https://github.com/dorssel/usbipd-win/releases) (o `winget install --exact dorssel.usbipd-win`). Instala también [Dispositivos Apple](https://apps.microsoft.com/detail/9np83lwlpz9k) (o iTunes) para que Windows tenga los drivers del iPhone. Conecta el iPhone, desbloquéalo, toca **Confiar**, y en una terminal **de administrador** ejecuta:
   ```powershell
   usbipd list
   usbipd bind --busid 1-4
   usbipd attach --wsl --busid 1-4
   ```
   ![usbipd list muestra la línea Apple Mobile Device; haz bind y attach con ese bus id](docs/img/windows-usbipd.svg)

   Usa el bus id de la línea «Apple Mobile Device». `bind` solo hace falta una vez y `attach` cada vez que conectes el iPhone. [Guía de Microsoft](https://learn.microsoft.com/es-es/windows/wsl/connect-usb)
3. **Swift en Ubuntu.** Abre **Ubuntu** desde el menú Inicio e instala Swift siguiendo [swift.org/install/linux](https://www.swift.org/install/linux/); ahí está el instalador `swiftly`. Comprueba que funciona con `swift --version`. Luego ejecuta:
   ```bash
   sudo apt-get install -y usbmuxd libimobiledevice-utils
   ```
4. **Xcode.xip.** xtool necesita el SDK de iOS que viene dentro de Xcode. Descarga el `.xip` con el navegador de Windows desde [developer.apple.com/download/all](https://developer.apple.com/download/all/?q=Xcode) (inicia sesión con tu Apple ID; sirve uno gratis). No lo instalas: solo le pasas el archivo a xtool.
5. **xtool.** En Ubuntu ejecuta: [documentación de xtool](https://github.com/xtool-org/xtool)
   ```bash
   curl -fL "https://github.com/xtool-org/xtool/releases/latest/download/xtool-$(uname -m).AppImage" -o xtool
   chmod +x xtool && sudo mv xtool /usr/local/bin/
   xtool setup
   ```
   `xtool setup` te pregunta cómo iniciar sesión: elige **Password** para un Apple ID gratis, o API Key si pagas el Developer Program. Después te pide la ruta del Xcode.xip. Los archivos de Windows están en `/mnt/c`, por ejemplo `/mnt/c/Users/<tú>/Downloads/Xcode_27.1.xip`.
6. **Tu identificador.** Edita `ios/xtool.yml` y cambia `bundleID: com.example.airclaude` por uno tuyo, como `com.tunombre.airclaude`.
7. **Compila e instala.** Con el iPhone conectado, ejecuta:
   ```bash
   cd /mnt/c/Users/<tú>/AirClaude/ios
   xtool dev
   ```
   La primera compilación tarda varios minutos. xtool firma la app con tu Apple ID y la instala.
8. **En el iPhone**, activa el **Modo de desarrollador**. Después confía en tu Apple ID en **Ajustes → General → VPN y gestión de dispositivos** y abre AirClaude.

   ![Ajustes del iPhone: activa el Modo de desarrollador y confía en tu Apple ID](docs/img/iphone-trust.svg)

> **Cada 7 días** (Apple ID gratis): conecta el iPhone, ejecuta `usbipd attach --wsl --busid <id>` en Windows y otra vez `xtool dev` en Ubuntu.
>
> **Posible limitación con xtool:** las frases de Siri salen de un paso de compilación de Xcode que xtool puede no hacer. Todo lo demás funciona igual: los gestos de los AirPods, asentir, la voz, las imágenes y los tokens.

### W3. Arranca Claude en Windows

Haz doble clic en **`start.cmd`** (o ejecuta `.\start.cmd`). Muestra el **Servidor** (la IP del PC en tu wifi, o su nombre de Tailscale), el **Puerto** y el **Token**, arranca la voz Kokoro y mantiene el PC despierto mientras la ventana esté abierta. Luego conecta la app como en el [paso 4](#4-conecta-la-app). El panel también está en http://localhost:18790.

Para usarlo con datos móviles, instala [Tailscale para Windows](https://tailscale.com/download/windows) en el PC y Tailscale en el iPhone, con la misma cuenta en los dos.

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
| Claude no puede mandar capturas (Mac) | La app donde corre `./start.sh` (Terminal, iTerm…) necesita permiso en **Ajustes del Sistema → Privacidad y seguridad → Grabación de pantalla**. Actívalo y reinicia `./start.sh` |
| Las capturas salen negras (Windows) | Algunos navegadores bloquean la captura con la aceleración por hardware activada. Desactiva «Usar aceleración de gráficos» en los ajustes del navegador y no dejes la ventana minimizada |
| El iPhone no se conecta al PC (Windows) | Permite **bun** en el Firewall de Windows para redes privadas (Seguridad de Windows → Firewall → Permitir una aplicación) y comprueba que tu wifi esté marcada como red *Privada* |
| `xtool dev` no ve el iPhone | Vuelve a ejecutar `usbipd attach --wsl --busid <id>` (cada vez que lo conectes), desbloquea el iPhone y toca Confiar |
| Te entiende mal o se queda en «Te escucho» | Activa el dictado (General → Teclado → Activar dictado) y comprueba que AirClaude → ⚙️ → Dictado dice *Listo*. Habla con los AirPods puestos |
| La voz suena robótica | iPhone → Ajustes → Accesibilidad → Contenido leído → Voces → Español → descarga una voz «Mejorada» o «Premium» |

## ⚠️ Seguridad: léelo

- Quien tenga tu **token** y llegue a tu Mac puede darle órdenes a tu Claude Code. Con eso tiene acceso a lo mismo que tu sesión: archivos, correo y lo que tengas conectado. **No compartas el token**, y no compartas tu Mac en Tailscale con otras personas.
- Si alguien más quiere usar AirClaude, que haga **su propia instalación** con su Mac y su cuenta.
- El token se guarda en `~/.claude/channels/airclaude/.channel-token`. Para cambiarlo, borra ese archivo y reinicia `./start.sh`.
- Este repositorio solo da permiso automático a la herramienta de **responder** (`.claude/settings.json`). Para todo lo demás, Claude te pedirá permiso en la terminal del Mac como siempre. Si vas a usarlo con el iPhone en el bolsillo, piensa bien qué permisos añades.

## Estructura

```
AirClaude/
├── setup.sh            Instalación en Mac (una vez)
├── start.sh            Arranca Claude con el canal en Mac (cada vez)
├── setup.cmd           Instalación en Windows (una vez)
├── start.cmd           Arranca Claude en Windows (cada vez)
├── windows/            Los scripts de PowerShell que usan setup.cmd y start.cmd
├── docs/img/           Imágenes de esta guía
├── channel/            Servidor MCP (Bun) que une el iPhone con Claude Code
├── tts/                Voz Kokoro local (los modelos se descargan aparte)
└── ios/
    ├── project.yml     Proyecto de Xcode (xcodegen, en Mac)
    ├── Package.swift   La misma app como paquete Swift, para xtool (Windows/Linux)
    ├── xtool.yml       Ajustes de xtool (tu bundle id)
    └── AirClaude/      App de iPhone (SwiftUI)
        ├── VoiceView.swift, VoiceViewModel.swift
        └── Shared/     Conexión, voz, gestos, cabeza, audio, Siri y el aspecto de cristal
```

## Créditos y licencia

Hecho por [@sleyeerz-byte](https://github.com/sleyeerz-byte). Basado en [VisionClaude](https://github.com/mrdulasolutions/visionclaude) de MR Dula Solutions. Licencia MIT (ver [LICENSE](LICENSE)).
