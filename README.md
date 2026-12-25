# 🎧 AirClaude

**English** · [Español](README.es.md)

**Talk to Claude Code from your AirPods.** Press the stem twice, speak, and Claude (running on your Mac or Windows PC, with access to your files, browser and tools) answers in your ear. Works with your iPhone locked in your pocket, on Wi-Fi or mobile data.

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
- **Screenshots like a chat app:** ask "go to … and send me a screenshot" and Claude opens it in your browser, captures it and the image appears in the chat. Tap it to zoom, share or save it to Photos.
- **Tokens per answer:** under each Claude message you see how many tokens that answer used (⚡ 2.3k tokens).
- **English or Spanish, whenever you like:** it listens in both at once and Claude answers in the language you spoke, with a voice for that language. ⚙️ → Language only changes the app's text (and wins when it can't tell). The Mac dashboard has an EN / ES toggle.
- **Light on tokens:** `start.sh` opens Claude in lean mode with only AirClaude and Claude in Chrome: about 23k tokens per call instead of ~70k with all your plugins, skills and connectors. Noises like "eh…" aren't sent. `AIRCLAUDE_FULL=1 ./start.sh` loads everything; `AIRCLAUDE_EFFORT=medium` makes it think more.
- **Tells you it heard you:** when the answer needs a while, Claude first says something like "give me a second, I'll check your calendar", and then answers.
- **Full sound quality while it waits:** the AirPods mic opens only when you nod; until then audio from other apps is not muffled. With the nod turned on, the iPhone's own mic stays on (orange dot) because iOS doesn't let an app turn the mic on from the background; that audio is discarded.
- **Connectors that sleep:** your claude.ai connectors (Calendar, Gmail, Dropi, Shopify…) cost nothing until you ask for one. "What do I have tomorrow?" wakes Calendar in a separate Claude that sees only that connector (~15 s the first time, ~7 s for follow-ups); after 10 minutes without asking it sleeps again. It can only read; to create, send or delete it asks you first. `AIRCLAUDE_CONNECTOR_MODEL` picks its model (haiku by default).
- **Switch model by voice:** "switch to Opus and check my calendar" runs the request in a separate Claude on Opus, with Chrome and your connectors (read-only unless you confirm). Claude doesn't restart, so nothing waits for you at the Mac. That Claude only sees what you ask it from then on, not the earlier conversation; follow-ups within 10 minutes continue with it, and "go back to Sonnet" returns to normal. Changing the model in the app's settings does restart Claude, and its development-channels warning needs an Enter on the Mac.

## What you need

| | |
|---|---|
| Computer | A **Mac** (macOS 14+, with Xcode) **or a Windows 10/11 PC** (see [Windows](#windows-pc-instead-of-a-mac)) |
| Claude Code | With your Claude account (Pro or Max plan): [install](https://docs.claude.com/en/docs/claude-code/setup) |
| iPhone | iOS 17 or later, plus a cable to install the app |
| Earbuds | AirPods (any model) or any Bluetooth earbuds with buttons. **Required**: the app only listens through their mic |
| Dictation | **Important.** iPhone Settings → General → Keyboard → **Enable Dictation**, with Spanish and/or English keyboards added. On iOS 26 AirClaude hears you with this dictation model; without it it barely understands you. AirClaude → ⚙️ → **Dictation** shows whether it's ready and downloads what's missing |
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

## Windows (PC instead of a Mac)

AirClaude also runs on a Windows 10/11 PC. Claude Code, the channel, the Kokoro voice and the screenshots run on Windows. The iPhone app is built and installed **without a Mac or Xcode**, using [xtool](https://github.com/xtool-org/xtool) inside WSL (Linux on Windows).

![Windows setup: Windows runs Claude every day, WSL is only for installing the app](docs/img/windows-setup.svg)

### W1. Prepare Windows (once)

1. Install [Git for Windows](https://git-scm.com/download/win) if you don't have it, then open **Terminal** (or PowerShell) and run:
   ```powershell
   git clone https://github.com/sleyeerz-byte/AirClaude.git
   cd AirClaude
   .\setup.cmd
   ```
   You can also double-click `setup.cmd` in File Explorer. It installs what's missing ([Bun](https://bun.sh), [uv](https://docs.astral.sh/uv/), [Claude Code](https://docs.claude.com/en/docs/claude-code/setup)), sets up the channel, offers to download the Kokoro voice (~340 MB), and opens port 18790 in the firewall if you run it as administrator.
2. Run `claude` once to sign in with your Claude account.
3. The first time the server starts, Windows asks about **bun**. Tick **Private networks** and click **Allow access**. Without this the iPhone can't connect.

   ![Windows Defender Firewall prompt: tick Private networks and click Allow access](docs/img/windows-firewall.svg)

### W2. Install the iPhone app with xtool (no Mac needed)

xtool builds iOS apps on Linux. On Windows it runs inside **WSL**. You do this once, and again every 7 days with a free Apple ID.

1. **WSL with Ubuntu.** In PowerShell **as administrator** run the line below, then restart the PC. Ubuntu asks you to create a Linux user and password. [Microsoft guide](https://learn.microsoft.com/windows/wsl/install)
   ```powershell
   wsl --install -d Ubuntu
   ```
2. **USB to WSL (usbipd).** Install [usbipd-win](https://github.com/dorssel/usbipd-win/releases) (or `winget install --exact dorssel.usbipd-win`). Also install Apple's [Apple Devices](https://apps.microsoft.com/detail/9np83lwlpz9k) app (or iTunes) so Windows has the iPhone drivers. Plug in the iPhone, unlock it, tap **Trust**, and in an **administrator** terminal run:
   ```powershell
   usbipd list
   usbipd bind --busid 1-4
   usbipd attach --wsl --busid 1-4
   ```
   ![usbipd list shows the Apple Mobile Device line; bind and attach that bus id](docs/img/windows-usbipd.svg)

   Use the bus id on the "Apple Mobile Device" line. `bind` is needed only once. `attach` is needed each time you plug the iPhone in. [Microsoft guide](https://learn.microsoft.com/windows/wsl/connect-usb)
3. **Swift in Ubuntu.** Open **Ubuntu** from the Start menu and install the Swift toolchain following [swift.org/install/linux](https://www.swift.org/install/linux/). The page includes the `swiftly` installer. Check it with `swift --version`. Then run:
   ```bash
   sudo apt-get install -y usbmuxd libimobiledevice-utils
   ```
4. **Xcode.xip.** xtool needs the iOS SDK that comes inside Xcode. Download the `.xip` file in your Windows browser from [developer.apple.com/download/all](https://developer.apple.com/download/all/?q=Xcode) (sign in with your Apple ID; a free one works). You don't install it, you only give xtool the file.
5. **xtool.** In Ubuntu run the commands below. [xtool docs](https://github.com/xtool-org/xtool)
   ```bash
   curl -fL "https://github.com/xtool-org/xtool/releases/latest/download/xtool-$(uname -m).AppImage" -o xtool
   chmod +x xtool && sudo mv xtool /usr/local/bin/
   xtool setup
   ```
   `xtool setup` asks how to sign in: choose **Password** for a free Apple ID, or API Key if you pay for the Developer Program. It also asks for the path to Xcode.xip. Windows files are under `/mnt/c`, for example `/mnt/c/Users/<you>/Downloads/Xcode_27.1.xip`.
6. **Your app id.** Edit `ios/xtool.yml` and change `bundleID: com.example.airclaude` to something of your own, such as `com.yourname.airclaude`.
7. **Build and install.** With the iPhone attached, run:
   ```bash
   cd /mnt/c/Users/<you>/AirClaude/ios
   xtool dev
   ```
   The first build takes several minutes. xtool signs the app with your Apple ID and installs it.
8. **On the iPhone**, turn on **Developer Mode**. Then trust your Apple ID under **Settings → General → VPN & Device Management**, and open AirClaude.

   ![iPhone settings: turn on Developer Mode, then trust your Apple ID](docs/img/iphone-trust.svg)

> **Every 7 days** (free Apple ID): plug in the iPhone, run `usbipd attach --wsl --busid <id>` in Windows and `xtool dev` in Ubuntu again.
>
> **Possible limitation with xtool:** the Siri phrases come from an Xcode build step that xtool may not run. Everything else works the same: the AirPods gestures, nodding, voice, images and tokens.

### W3. Start Claude on Windows

Double-click **`start.cmd`** (or run `.\start.cmd`). It shows the **Server** (your PC's IP on the Wi-Fi, or its Tailscale name), the **Port** and the **Token**, starts the Kokoro voice, and keeps the PC awake while the window is open. Then connect the app as in [step 4](#4-connect-the-app). The dashboard is also at http://localhost:18790.

For mobile data, install [Tailscale for Windows](https://tailscale.com/download/windows) and on the iPhone, and sign in with the same account on both.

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
| Claude can't send screenshots (Mac) | The app that runs `./start.sh` (Terminal, iTerm…) needs **System Settings → Privacy & Security → Screen Recording**. Turn it on and restart `./start.sh` |
| Screenshots are black (Windows) | Some browsers block captures with hardware acceleration on. Turn off "Use graphics acceleration" in the browser settings, or keep the window not minimized |
| The iPhone doesn't connect to the PC (Windows) | Allow **bun** in Windows Firewall on Private networks (Windows Security → Firewall → Allow an app), and check the Wi-Fi is set as a *Private* network |
| `xtool dev` doesn't see the iPhone | Run `usbipd attach --wsl --busid <id>` again (each time you plug it in), unlock the iPhone and tap Trust |
| It hears you badly or "Listening" never ends | Turn on dictation (General → Keyboard → Enable Dictation) and check AirClaude → ⚙️ → Dictation says *Ready*. Talk with AirPods in |
| The voice sounds robotic | iPhone Settings → Accessibility → Spoken Content → Voices → download an "Enhanced" or "Premium" voice |

## ⚠️ Security: read this

- Anyone who has your **token** and can reach your Mac can give orders to your Claude Code. That gives them access to whatever your session has: files, email, and anything you've connected. **Don't share the token**, and don't share your Mac on Tailscale with other people.
- If someone else wants to use AirClaude, they should do **their own setup** with their own Mac and account.
- The token is stored in `~/.claude/channels/airclaude/.channel-token`. To change it, delete that file and restart `./start.sh`.
- This repo only auto-allows the **reply** tool (`.claude/settings.json`). For everything else, Claude asks for permission in the Mac terminal as usual. If you'll use it with your iPhone in your pocket, think carefully about which permissions you add.

## Structure

```
AirClaude/
├── setup.sh            Setup on a Mac (once)
├── start.sh            Starts Claude with the channel on a Mac (every time)
├── setup.cmd           Setup on Windows (once)
├── start.cmd           Starts Claude on Windows (every time)
├── windows/            The PowerShell scripts behind setup.cmd and start.cmd
├── docs/img/           Pictures for this guide
├── channel/            MCP server (Bun) linking the iPhone to Claude Code
│   └── status.html     Mac dashboard (http://localhost:18790)
├── tts/                Local Kokoro voice (models downloaded apart)
└── ios/
    ├── project.yml     Xcode project (xcodegen, on a Mac)
    ├── Package.swift   Same app as a Swift package, for xtool (Windows/Linux)
    ├── xtool.yml       xtool settings (your bundle id)
    └── AirClaude/      iPhone app (SwiftUI)
        ├── VoiceView.swift, VoiceViewModel.swift
        └── Shared/     Connection, voice, gestures, head tracking, audio, Siri and the glass look
```

## Credits and license

Made by [@sleyeerz-byte](https://github.com/sleyeerz-byte). Based on [VisionClaude](https://github.com/mrdulasolutions/visionclaude) by MR Dula Solutions. MIT license (see [LICENSE](LICENSE)).
