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
- **Sin punto naranja entre preguntas:** el micrófono solo se enciende cuando haces el gesto.
- **Siempre conectado:** si cortas los datos y los vuelves a activar, se reconecta al instante.
  - Si preguntas sin red, guarda la pregunta y la envía en cuanto vuelve la conexión, durante un máximo de 15 minutos.
- **En segundo plano:** sigue funcionando con la pantalla apagada.
- **En inglés o en español:** la app viene en inglés; cámbiala a español en ⚙️ → Idioma. El reconocimiento de voz es en el propio iPhone, y Claude responde en tu idioma, breve y para oír. El panel del Mac tiene un botón EN / ES.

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
└── ios/
    ├── project.yml     Proyecto (xcodegen)
    └── AirClaude/      App de iPhone (SwiftUI)
        ├── VoiceView.swift, VoiceViewModel.swift
        └── Shared/     Conexión, voz, gestos y audio
```

## Créditos y licencia

Hecho por [@sleyeerz-byte](https://github.com/sleyeerz-byte). Basado en [VisionClaude](https://github.com/mrdulasolutions/visionclaude) de MR Dula Solutions. Licencia MIT (ver [LICENSE](LICENSE)).
