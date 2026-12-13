# 🎧 AirClaude

**English** · [Español](README.es.md)

**Talk to Claude Code from your AirPods.** Press the stem twice, speak, and Claude (running on your Mac, with access to your files, browser and tools) answers in your ear. Works with your iPhone locked in your pocket, on Wi-Fi or mobile data.

It's a voice-only version of [VisionClaude](https://github.com/mrdulasolutions/visionclaude): no camera or glasses, just microphone and voice.

```
AirPods ──► iPhone (AirClaude app) ──► Mac: AirClaude channel ──► Claude Code
   ▲                                                                │
   └────────────────────── spoken answer ◄──────────────────────────┘
```

## What it does

- **AirPods gesture to talk:** double press on the stem. You can switch it to triple or single press, or activate it by saying "Claude …".
  - High beep: it's listening.
  - Low beep: sent. It sends when you stop talking, or when you repeat the gesture.
- **Hands-free too:** nod twice to talk, shake your head to silence it, or ask Siri with the iPhone locked. See [Ways to start talking](#ways-to-start-talking-and-audio-settings).
- **Natural free voice:** Kokoro runs on your Mac; choose the voice and the Claude model (Haiku, Sonnet, Opus) from the app.
- **Always connected:** if you turn mobile data off and on again, it reconnects instantly.
  - If you ask with no connection, it keeps the question and sends it when you're back online, for up to 15 minutes.
- **In the background:** keeps working with the screen off.
- **English or Spanish:** the app is in English by default; switch to Spanish in ⚙️ → Language. Claude answers in your language, short and made for listening. The Mac dashboard has an EN / ES toggle.

## What you need

| | |
|---|---|
| Mac | macOS 14 or later, with **Xcode** (free on the App Store) |
| Claude Code | With your Claude account (Pro or Max plan): [install](https://docs.claude.com/en/docs/claude-code/setup) |
| iPhone | iOS 17 or later, plus a cable to install the app |
| Earbuds | AirPods (any model) or any Bluetooth earbuds with buttons |
| Apple ID | A **free** one is fine |
| Optional | [Tailscale](https://tailscale.com) (free) to use it **away from home** on mobile data |

## Setup (about 15 minutes)

### 1. Download and prepare your Mac

```bash
git clone https://github.com/sleyeerz-byte/AirClaude.git
cd AirClaude
./setup.sh
```

`setup.sh` does the following:
- Installs anything missing (xcodegen and Bun, via Homebrew).
- Sets up the server.
- Asks for your **Team ID**, found in Xcode → Settings → Accounts → your Apple ID.
- Generates the Xcode project.

> No Apple ID in Xcode? Open Xcode → Settings → Accounts → **+** → Apple ID. A free account shows up as "Personal Team".

### 2. Install the app on your iPhone

1. `open ios/AirClaude.xcodeproj`
2. Plug in your iPhone and unlock it. If asked, tap "Trust".
3. On the iPhone, turn on **Settings → Privacy & Security → Developer Mode**. The iPhone restarts.
4. In Xcode, pick your iPhone at the top and press **▶**.
5. The first time, the iPhone says "Untrusted Developer". Go to **Settings → General → VPN & Device Management**, tap your Apple ID and tap **Trust**. Press ▶ again.

> With a free Apple ID the app **expires after 7 days**: plug in your iPhone and press ▶ again, and it works again in a minute. With the Apple Developer Program (99 USD/year) it lasts a year and you can use TestFlight.

### 3. Start Claude on your Mac

```bash
./start.sh
```

It shows the **Server, Port and Token**. Keep that window open: it's the Claude session that listens to you. Your Mac won't sleep while it's open and plugged in.

The first time, Claude Code asks you to confirm loading the development channel: accept.

### 4. Connect the app

> 💡 With `./start.sh` running, open **http://localhost:18790** on your Mac. It's the AirClaude dashboard: the three values with copy buttons, whether the iPhone is connected, whether Tailscale is on, and usage tips.

In the app tap ⚙️, enter the **Server**, **Port** and **Token**, and tap **Connect**. The dot should turn green.

Now press the AirPods stem twice, wait for the high beep, and say something like: *"what's on my plate today?"*.

## Using it away from home (mobile data)

On the same Wi-Fi, the Mac's `.local` name is enough. To use it **from anywhere**:

1. Install Tailscale on your Mac (`brew install --cask tailscale-app`) and on your iPhone (App Store). Sign in **with the same account** on both.
2. Run `./start.sh` again: it now shows a server like `my-mac.your-net.ts.net`.
3. In the app, use that name as the server.
4. On the iPhone, keep Tailscale on (the "VPN On Demand" option keeps it running).

Your Mac must be **on, online, and running `./start.sh`**.

## AirPods gestures

| Gesture (AirPods 4 / Pro) | What it does in AirClaude |
|---|---|
| Double press | **Talk** (default). Repeat to send or to stop the answer |
| Triple press | Alternative option (Settings → Gesture) |
| Single press | Alternative option (you lose play/pause) |
| Press and hold | Siri (unchanged) |

If another app is playing music, the gestures go to that app until you pause it. That's an iOS rule. The big on-screen button always does the same as the gesture.

## Voices

Claude's answers are read aloud with **Kokoro**, a free, open-source voice (Apache-2.0) that runs on your Mac at `127.0.0.1:18791`. Nothing leaves your Mac. If Kokoro isn't running, the iPhone reads the answer with its own voice.

Set it up once (needs [uv](https://docs.astral.sh/uv/)):

```bash
mkdir -p tts/models && cd tts/models
curl -LO https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.0/kokoro-v1.0.onnx
curl -LO https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.0/voices-v1.0.bin
```

From then on `./start.sh` starts it by itself (log: `~/.claude/channels/airclaude/tts.log`). The models (about 350 MB) are not in this repository.

Pick the voice in the app (⚙️ → Voice; tap ▶ to hear a sample) or in the Mac dashboard:

| Voice | Language | |
|---|---|---|
| `em_alex` | Spanish | male (default) |
| `ef_dora` | Spanish | female |
| `em_santa` | Spanish | male, deeper |
| `am_michael` | English | male |
| `af_heart` | English | female |
| `iphone` | any | the iPhone's own voice, no Mac needed |

The **Claude model** is chosen in the same place: Haiku (fastest), Sonnet (default) or Opus (smartest). Changing it restarts Claude on the Mac with `--continue`, so the conversation carries on.

## Ways to start talking, and audio settings

| Option | How it works |
|---|---|
| AirPods press | Double press (or triple / single) on the stem. High chime: listening. Low chime: sent |
| **Double nod** | Nod "yes" twice with your AirPods in. Works with the iPhone locked or inside another app |
| **Shake your head "no"** | Silences Claude while it talks, or cancels while it listens |
| Siri, unlocked | "Hey Siri, Hablar con Claude" opens the app and starts listening |
| Siri, locked | "Hey Siri, Preguntar a Claude" asks and reads the answer without unlocking |
| On-screen button | Always does the same as the gesture |

**Pocket mode (double nod).** iOS doesn't let an app turn the microphone on from the background, so with the nod turned on the iPhone keeps its own mic ready in standby, and you'll see the orange dot. Nothing is recorded or sent until you nod. To save battery it switches itself off after 90 s without the Mac (on a flight, for example), after 30 s without AirPods, or in Low Power Mode; it comes back when you open AirClaude.

**How the audio behaves:**

- **AirPods mic while you talk:** standby listens on the iPhone mic; when you start talking it switches to the AirPods mic, which hears you much better, and switches back afterwards.
- **Music while Claude thinks:** your music (Apple Music) is paused while you speak, comes back while Claude works, and pauses again only for the answer.
- **Pause before sending** (⚙️ → Activation): how long you have to stay quiet before your question is sent. Raise it if you get cut off mid-sentence.
- **Smarter transcription:** speech recognition is told the names you'll probably say (Claude, Chrome, Gmail, YouTube…), and Claude is told it's reading a voice transcript, so "clavo" or "cloud" become Claude.
- **Websites:** when you ask to open, check or search a website, Claude always does it with the **Claude in Chrome** extension in your Chrome, and tells you if it isn't connected.

## Troubleshooting

| Problem | Fix |
|---|---|
| The dot stays yellow | Check that `./start.sh` is running, that server, port and token are right, and that the iPhone and Mac are on the same Wi-Fi or have Tailscale on |
| "unauthorized" | The token doesn't match. Copy it again from `./start.sh` or from http://localhost:18790 on the Mac |
| The gesture does nothing | Check "Last gesture detected" in Settings. If it's empty, pause music in other apps and open AirClaude once |
| The app won't open after a few days | It expired (free Apple ID): plug in the iPhone and press ▶ in Xcode |
| Claude answers in Terminal but not on the iPhone | Use the `./start.sh` in this folder: it loads the channel and the permission to reply |
| The voice sounds robotic | iPhone Settings → Accessibility → Spoken Content → Voices → download an "Enhanced" or "Premium" voice |

## ⚠️ Security: read this

- Anyone who has your **token** and can reach your Mac can give orders to your Claude Code. That gives them access to whatever your session has: files, email, and anything you've connected. **Don't share the token**, and don't share your Mac on Tailscale with other people.
- If someone else wants to use AirClaude, they should do **their own setup** with their own Mac and account.
- The token is stored in `~/.claude/channels/airclaude/.channel-token`. To change it, delete that file and restart `./start.sh`.
- This repo only auto-allows the **reply** tool (`.claude/settings.json`). For everything else, Claude asks for permission in the Mac terminal as usual. If you'll use it with your iPhone in your pocket, think carefully about which permissions you add.

## Structure

```
AirClaude/
├── setup.sh            Setup (once)
├── start.sh            Starts Claude with the channel (every time)
├── channel/            MCP server (Bun) linking the iPhone to Claude Code
│   └── status.html     Mac dashboard (http://localhost:18790)
├── tts/                Local Kokoro voice (models downloaded apart)
└── ios/
    ├── project.yml     Project (xcodegen)
    └── AirClaude/      iPhone app (SwiftUI)
        ├── VoiceView.swift, VoiceViewModel.swift
        └── Shared/     Connection, voice, gestures, head tracking, audio, Siri and the glass look
```

## Credits and license

Made by [@sleyeerz-byte](https://github.com/sleyeerz-byte). Based on [VisionClaude](https://github.com/mrdulasolutions/visionclaude) by MR Dula Solutions. MIT license (see [LICENSE](LICENSE)).
