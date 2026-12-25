#!/usr/bin/env bun
/**
 * AirClaude Channel for Claude Code.
 *
 * Bridges an iOS app (camera + voice + Meta Ray-Ban glasses) into a running
 * Claude Code session via the MCP channel contract. Messages from the phone
 * arrive over WebSocket/HTTP and are pushed as channel notifications. Claude
 * replies via the reply tool, which forwards back to the iOS app.
 *
 * Supports:
 *  - Text messages (voice transcriptions)
 *  - Image uploads (camera frames, glasses frames)
 *  - Voice + image combo (describe what I see)
 *  - File attachments
 *  - ElevenLabs TTS for voice responses
 */

import { Server } from '@modelcontextprotocol/sdk/server/index.js'
import { StdioServerTransport } from '@modelcontextprotocol/sdk/server/stdio.js'
import {
  ListToolsRequestSchema,
  CallToolRequestSchema,
} from '@modelcontextprotocol/sdk/types.js'
import { readFileSync, writeFileSync, mkdirSync, statSync, copyFileSync, existsSync, readdirSync } from 'fs'
import { homedir, networkInterfaces } from 'os'
import { join, extname, basename } from 'path'
import type { ServerWebSocket } from 'bun'

// ── Config ──────────────────────────────────────────────────────────────────
const PORT = Number(process.env.AIRCLAUDE_PORT ?? 18790)
const STATE_DIR = join(homedir(), '.claude', 'channels', 'airclaude')
const INBOX_DIR = join(STATE_DIR, 'inbox')    // images from phone
const OUTBOX_DIR = join(STATE_DIR, 'outbox')  // files from Claude
const ENV_FILE = join(STATE_DIR, '.env')

// Load .env for ElevenLabs key
try {
  for (const line of readFileSync(ENV_FILE, 'utf8').split('\n')) {
    const m = line.match(/^(\w+)=(.*)$/)
    if (m && process.env[m[1]] === undefined) process.env[m[1]] = m[2]
  }
} catch {}

let ELEVENLABS_KEY = process.env.ELEVENLABS_API_KEY ?? ''
const ELEVENLABS_VOICE = process.env.ELEVENLABS_VOICE_ID ?? 'XB0fDUnXU5powFXDhCwa' // Charlotte
const ELEVENLABS_MODEL = 'eleven_flash_v2_5'

// ── Auth ──────────────────────────────────────────────────────────────────
// Generate a random token on first run, save it, reuse on restarts
function loadOrCreateToken(): string {
  const tokenFile = join(STATE_DIR, '.channel-token')
  try {
    const existing = readFileSync(tokenFile, 'utf8').trim()
    if (existing.length >= 16) return existing
  } catch {}
  // Generate a 32-char hex token
  const token = Array.from(crypto.getRandomValues(new Uint8Array(16)))
    .map(b => b.toString(16).padStart(2, '0'))
    .join('')
  mkdirSync(STATE_DIR, { recursive: true })
  writeFileSync(tokenFile, token, { mode: 0o600 })
  return token
}
const CHANNEL_TOKEN = process.env.AIRCLAUDE_TOKEN ?? loadOrCreateToken()

function checkAuth(req: Request): boolean {
  // Check Authorization header: "Bearer <token>"
  const authHeader = req.headers.get('authorization')
  if (authHeader === `Bearer ${CHANNEL_TOKEN}`) return true
  // Check query param: ?token=<token>
  const url = new URL(req.url)
  if (url.searchParams.get('token') === CHANNEL_TOKEN) return true
  return false
}

function unauthorized(): Response {
  return Response.json(
    { error: 'unauthorized', hint: 'Set the channel token in iOS app Settings → Channel Token' },
    { status: 401 }
  )
}

// ── Types ───────────────────────────────────────────────────────────────────
type WireOut =
  | { type: 'reply'; id: string; text: string; audio_url?: string; images?: string[]; tokens?: TurnTokens }
  | { type: 'status'; status: string }
  | { type: 'thinking'; text: string }
  | { type: 'settings'; nod: boolean }
  | { type: 'tokens'; id: string; tokens: TurnTokens }
  | { type: 'interim'; text: string; audio_url?: string }

type TurnTokens = { total: number; output: number; context: number }

// ── Tokens used to answer: read from Claude Code's transcript of this project ──
/** Sum the API usage of Claude's turn since the iPhone message it is answering */
function turnTokens(replyTo?: string): TurnTokens | undefined {
  try {
    const dir = join(homedir(), '.claude', 'projects', process.cwd().replace(/[^a-zA-Z0-9]/g, '-'))
    const newest = readdirSync(dir).filter(f => f.endsWith('.jsonl'))
      .map(f => ({ f, t: statSync(join(dir, f)).mtimeMs })).sort((a, b) => b.t - a.t)[0]
    if (!newest) return
    const lines = readFileSync(join(dir, newest.f), 'utf8').trimEnd().split('\n')
    const seen = new Set<string>()
    let total = 0, output = 0, context = 0
    for (let i = lines.length - 1; i >= 0; i--) {
      let e: any
      try { e = JSON.parse(lines[i]) } catch { continue }
      if (e.type === 'user') {
        const c = e.message?.content
        const text = typeof c === 'string' ? c : Array.isArray(c) ? c.map((b: any) => b.text ?? '').join('') : ''
        if (text.includes('<channel source="airclaude"') && (!replyTo || text.includes(replyTo))) break
        continue
      }
      const u = e.type === 'assistant' ? e.message?.usage : undefined
      if (!u || seen.has(e.message.id)) continue
      seen.add(e.message.id)   // one API call is written as several lines
      const fresh = (u.input_tokens ?? 0) + (u.cache_creation_input_tokens ?? 0)
      total += fresh + (u.output_tokens ?? 0)
      output += u.output_tokens ?? 0
      context = Math.max(context, fresh + (u.cache_read_input_tokens ?? 0))
    }
    return total ? { total, output, context } : undefined
  } catch { return }
}

/** Claude Code writes the call that sent the reply to its transcript a moment later: count
 *  again for a few seconds and send the complete figure (before, one-step answers had none) */
function followTokens(id: string, replyTo: string | undefined, sent: TurnTokens | undefined) {
  let last = sent?.total ?? 0
  for (const delay of [1000, 2500, 5000, 10000]) {
    setTimeout(() => {
      const t = turnTokens(replyTo)
      if (!t || t.total === last) return
      last = t.total
      const pending = unacked.get(id)
      if (pending?.msg.type === 'reply') pending.msg.tokens = t
      broadcast({ type: 'tokens', id, tokens: t })
    }, delay)
  }
}

// ── Screenshots of a Mac window (the browser by default) ──────────────────────
const BROWSERS = ['Google Chrome', 'Brave Browser', 'Arc', 'Microsoft Edge', 'Safari', 'Firefox']
/** The browser where the Claude extension runs goes first: with Chrome and Brave both open,
 *  the page Claude opened is in that one */
function browsersToCapture(): string[] {
  const ps = Bun.spawnSync(['ps', '-axo', 'ppid=,command=']).stdout.toString()
  const hosts = [...ps.matchAll(/^\s*(\d+) .*--chrome-native-host/gm)].map(m => procInfo(Number(m[1]))?.cmd ?? '')
  const first = BROWSERS.filter(b => hosts.some(cmd => cmd.includes(`/${b}.app/`)))
  return [...first, ...BROWSERS.filter(b => !first.includes(b))]
}
const WINDOW_LIST_JS = `ObjC.import('CoreGraphics');
function run(argv) {
  const want = argv.map(a => a.toLowerCase());
  const list = ObjC.deepUnwrap(ObjC.castRefToObject($.CGWindowListCopyWindowInfo($.kCGWindowListOptionAll, 0))) || [];
  const ok = list.filter(w => w.kCGWindowLayer === 0 && w.kCGWindowBounds && w.kCGWindowBounds.Width > 300 && w.kCGWindowBounds.Height > 200);
  for (const name of want) {
    const wins = ok.filter(w => (w.kCGWindowOwnerName || '').toLowerCase() === name || (want.length === 1 && (w.kCGWindowOwnerName || '').toLowerCase().includes(name)));
    wins.sort((a, b) => (b.kCGWindowIsOnscreen ? 1 : 0) - (a.kCGWindowIsOnscreen ? 1 : 0));
    if (wins.length) return wins[0].kCGWindowNumber + '\\t' + wins[0].kCGWindowOwnerName;
  }
  return '';
}`

const IS_WINDOWS = process.platform === 'win32'

/** Windows: capture the window of a browser process with PrintWindow (works even if covered) */
const WINDOWS_CAPTURE_PS = `param([string]$Out, [string]$Names)
Add-Type -AssemblyName System.Drawing
Add-Type @"
using System; using System.Runtime.InteropServices;
public class W {
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr dc, uint f);
  [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
  public struct RECT { public int L, T, R, B; }
}
"@
$p = $null
foreach ($n in $Names.Split(',')) {
  $p = Get-Process -Name $n -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1
  if ($p) { break }
}
if (-not $p) { Write-Output "NOWINDOW"; exit 0 }
$h = $p.MainWindowHandle
if ([W]::IsIconic($h)) { [W]::ShowWindow($h, 9) | Out-Null; Start-Sleep -Milliseconds 400 }
$r = New-Object W+RECT; [W]::GetWindowRect($h, [ref]$r) | Out-Null
$w = $r.R - $r.L; $hh = $r.B - $r.T
$bmp = New-Object System.Drawing.Bitmap $w, $hh
$g = [System.Drawing.Graphics]::FromImage($bmp); $dc = $g.GetHdc()
[W]::PrintWindow($h, $dc, 2) | Out-Null
$g.ReleaseHdc($dc); $g.Dispose()
if ($w -gt 1600) {
  $nh = [int]($hh * 1600 / $w); $small = New-Object System.Drawing.Bitmap 1600, $nh
  $g2 = [System.Drawing.Graphics]::FromImage($small); $g2.InterpolationMode = 'HighQualityBicubic'
  $g2.DrawImage($bmp, 0, 0, 1600, $nh); $g2.Dispose(); $bmp.Dispose(); $bmp = $small
}
$bmp.Save($Out, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
Write-Output $p.ProcessName`
const WINDOWS_BROWSERS = ['chrome', 'brave', 'msedge', 'arc', 'firefox']

async function captureWindowWindows(app?: string): Promise<{ path?: string; error?: string }> {
  const ps = join(STATE_DIR, 'capture.ps1')
  writeFileSync(ps, WINDOWS_CAPTURE_PS)
  mkdirSync(OUTBOX_DIR, { recursive: true })
  const path = join(OUTBOX_DIR, `shot-${Date.now()}.png`)
  const names = app ? app.toLowerCase().replace(/\.exe$/, '').replace(/^google /, '').replace(/ browser$/, '') : WINDOWS_BROWSERS.join(',')
  const r = Bun.spawnSync(['powershell', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ps, '-Out', path, '-Names', names])
  const out = r.stdout.toString().trim()
  if (out === 'NOWINDOW') return { error: `No open window found for ${app ?? 'any browser'}.` }
  if (r.exitCode !== 0 || !existsSync(path)) return { error: `Capture failed: ${r.stderr.toString().slice(0, 300)}` }
  return { path }
}

async function captureWindow(app?: string): Promise<{ path?: string; error?: string }> {
  if (IS_WINDOWS) return captureWindowWindows(app)
  const apps = app ? [app] : browsersToCapture()
  const js = join(STATE_DIR, 'windows.js')
  writeFileSync(js, WINDOW_LIST_JS)
  const found = Bun.spawnSync(['osascript', '-l', 'JavaScript', js, ...apps]).stdout.toString().trim()
  if (!found) return { error: `No open window found for ${app ?? 'any browser'}.` }
  const [winId, owner] = found.split('\t')
  mkdirSync(OUTBOX_DIR, { recursive: true })
  const path = join(OUTBOX_DIR, `shot-${Date.now()}.png`)
  const res = Bun.spawnSync(['screencapture', '-x', '-o', '-l', winId, path])
  if (res.exitCode !== 0 || !existsSync(path)) {
    return { error: `macOS blocked the capture of ${owner}: the app running Claude Code (e.g. Terminal) needs ` +
      'Screen Recording permission in System Settings → Privacy & Security → Screen Recording. Tell the user that.' }
  }
  log(`📸 ${owner}`)
  // Keep it light for the phone: at most 1600 px wide
  Bun.spawnSync(['sips', '-Z', '1600', path])
  return { path }
}

const clients = new Set<ServerWebSocket<unknown>>()
let seq = 0
let repliesSent = 0

/** Replies the iPhone hasn't confirmed yet: sent again when it reconnects (for 15 minutes),
 *  so an answer isn't lost if the phone was offline or asleep when Claude finished. */
const unacked = new Map<string, { msg: WireOut; at: number }>()
const UNACKED_TTL = 15 * 60_000

function resendUnacked(ws?: ServerWebSocket<unknown>) {
  const now = Date.now()
  for (const [id, u] of unacked) {
    if (now - u.at > UNACKED_TTL) { unacked.delete(id); continue }
    const data = JSON.stringify(u.msg)
    if (ws) ws.send(data)
    else for (const c of clients) if (c.readyState === 1) c.send(data)
  }
}
// A socket can look open while the phone is gone: keep retrying until it confirms
setInterval(() => { if (unacked.size && clients.size) resendUnacked() }, 20_000)

// Activity log (last 50 messages)
type ActivityEntry = { ts: string; direction: 'in' | 'out'; source: string; text: string; hasImage?: boolean }
const activityLog: ActivityEntry[] = []
function logActivity(entry: ActivityEntry) {
  activityLog.unshift(entry)
  if (activityLog.length > 50) activityLog.length = 50
}

/** Siri (/ask) requests waiting for Claude's next reply */
const replyWaiters: ((text: string) => void)[] = []

function nextId() { return `vc${Date.now()}-${++seq}` }

function broadcast(m: WireOut) {
  const data = JSON.stringify(m)
  for (const ws of clients) if (ws.readyState === 1) ws.send(data)
}

function log(msg: string) {
  process.stderr.write(`[airclaude] ${msg}\n`)
}

// ── ElevenLabs TTS ──────────────────────────────────────────────────────────
// ── Settings chosen from the app / dashboard: voice and Claude model ─────────
const SETTINGS_FILE = join(STATE_DIR, 'settings.json')
const RESTART_FLAG = join(STATE_DIR, '.restart')
const MODELS = ['haiku', 'sonnet', 'opus'] as const
// 'iphone' = the phone's own voice; the rest are Kokoro voices
const VOICES = [
  { id: 'em_alex', name: 'Alex', lang: 'es' },
  { id: 'ef_dora', name: 'Dora', lang: 'es' },
  { id: 'em_santa', name: 'Santa', lang: 'es' },
  { id: 'am_michael', name: 'Michael', lang: 'en' },
  { id: 'af_heart', name: 'Heart', lang: 'en' },
  { id: 'iphone', name: 'iPhone', lang: '' },
] as const
type Settings = { model: string; voice: string; nod?: boolean }  // nod: double nod with AirPods starts listening

function loadSettings(): Settings {
  const s: Settings = { model: 'sonnet', voice: 'em_alex' }
  try { Object.assign(s, JSON.parse(readFileSync(SETTINGS_FILE, 'utf8'))) } catch {}
  return s
}
let settings = loadSettings()

function saveSettings() {
  mkdirSync(STATE_DIR, { recursive: true })
  writeFileSync(SETTINGS_FILE, JSON.stringify(settings, null, 2) + '\n')
}

/** Parent pid, name and command line of a process (macOS/Linux: ps; Windows: CIM) */
function procInfo(pid: number): { ppid: number; name: string; cmd: string } | undefined {
  try {
    if (IS_WINDOWS) {
      const out = Bun.spawnSync(['powershell', '-NoProfile', '-Command',
        `$p = Get-CimInstance Win32_Process -Filter "ProcessId=${pid}"; "$($p.ParentProcessId)\`t$($p.Name)\`t$($p.CommandLine)"`])
        .stdout.toString().trim()
      const [ppid, name, ...cmd] = out.split('\t')
      return ppid ? { ppid: Number(ppid), name: name ?? '', cmd: cmd.join('\t') } : undefined
    }
    const out = Bun.spawnSync(['ps', '-o', 'ppid=,comm=', '-p', String(pid)]).stdout.toString().trim()
    const [ppid, ...comm] = out.split(/\s+/)
    const cmd = Bun.spawnSync(['ps', '-o', 'command=', '-p', String(pid)]).stdout.toString().trim()
    return ppid ? { ppid: Number(ppid), name: comm.join(' ').split('/').pop() ?? '', cmd } : undefined
  } catch { return }
}

/** The running model is fixed when Claude starts: restart it (start.sh brings it back
 *  with --continue and the new --model, keeping the conversation). */
function restartClaudeForModel() {
  let pid = process.ppid
  for (let i = 0; i < 3 && pid > 1; i++) {
    const info = procInfo(pid)
    if (!info) break
    // Windows: claude.exe, or node running Claude Code's cli.js
    if (info.name.toLowerCase().startsWith('claude') || /claude-code|[\\/]claude(\.exe)?["\s]/i.test(info.cmd)) {
      writeFileSync(RESTART_FLAG, settings.model)
      log(`model → ${settings.model}: restarting Claude (pid ${pid})`)
      const target = pid
      setTimeout(() => {
        if (IS_WINDOWS) Bun.spawnSync(['taskkill', '/PID', String(target), '/T', '/F'])
        else process.kill(target, 'SIGTERM')
      }, 800)
      return true
    }
    pid = info.ppid
  }
  log('model saved; could not find the Claude process, restart ./start.sh to apply it')
  return false
}

// Free local voice (Kokoro, open source) running on this Mac: see ../tts/kokoro_server.py
const LOCAL_TTS_URL = process.env.AIRCLAUDE_TTS_URL ?? 'http://127.0.0.1:18791/tts'

const ES_WORDS = new Set(('que el la los las es para con por pero oye mira bueno y a de del en un una te tu tus mi mis me se lo le ' +
  'su al si no ya dale vale listo claro aqui ahi hoy cuando como esta este eso hay tienes puedo quieres reviso busco abro dame ' +
  'segundo cambio voy fue son muy mas o nada todo ahora').split(' '))
const EN_WORDS = new Set(('the is are was and to of in on for with you your it its this that i im ill me my a an be have has not no ' +
  'do does can will just let give check second sure okay there here what when how got now all done nothing').split(' '))
let lastLang: 'es' | 'en' | undefined   // language of the user's last message: Claude answers in it

/** Which language to read a sentence in. Common words decide; when they don't, the user's language */
function spokenLang(text: string): 'es' | 'en' {
  if (/[áéíóúñ¿¡]/i.test(text)) return 'es'
  const words = text.toLowerCase().replace(/['’]/g, '').match(/[a-z]+/g) ?? []
  const es = words.filter(w => ES_WORDS.has(w)).length
  const en = words.filter(w => EN_WORDS.has(w)).length
  if (Math.abs(es - en) >= 2) return es > en ? 'es' : 'en'
  if (lastLang) return lastLang
  if (es !== en) return es > en ? 'es' : 'en'
  return VOICES.find(v => v.id === settings.voice)?.lang === 'en' ? 'en' : 'es'
}

async function generateLocalTTS(text: string): Promise<string | undefined> {
  if (settings.voice === 'iphone') return undefined
  const chosen = VOICES.find(v => v.id === settings.voice)
  const lang = spokenLang(text)
  // A Spanish voice can't read English well (and vice versa): use the default for that language
  const voice = chosen && chosen.lang === lang ? chosen.id : undefined
  try {
    const resp = await fetch(LOCAL_TTS_URL, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ text, lang, voice }),
      signal: AbortSignal.timeout(30_000),
    })
    if (!resp.ok) {
      log(`Local TTS error: ${resp.status}`)
      return undefined
    }
    mkdirSync(OUTBOX_DIR, { recursive: true })
    const name = `tts-${Date.now()}.wav`
    writeFileSync(join(OUTBOX_DIR, name), Buffer.from(await resp.arrayBuffer()))
    return `/files/${name}`
  } catch {
    return undefined // not running: the iPhone reads it with its own voice
  }
}

async function generateTTS(text: string): Promise<string | undefined> {
  if (!ELEVENLABS_KEY) return generateLocalTTS(text)
  try {
    const resp = await fetch(
      `https://api.elevenlabs.io/v1/text-to-speech/${ELEVENLABS_VOICE}`,
      {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'xi-api-key': ELEVENLABS_KEY,
        },
        body: JSON.stringify({
          text: text.slice(0, 2000),
          model_id: ELEVENLABS_MODEL,
          voice_settings: { stability: 0.5, similarity_boost: 0.75 },
        }),
      }
    )
    if (!resp.ok) {
      log(`TTS error: ${resp.status}`)
      return undefined
    }
    mkdirSync(OUTBOX_DIR, { recursive: true })
    const buf = Buffer.from(await resp.arrayBuffer())
    const name = `tts-${Date.now()}.mp3`
    writeFileSync(join(OUTBOX_DIR, name), buf)
    return `/files/${name}`
  } catch (e) {
    log(`TTS error: ${e}`)
    return undefined
  }
}

// ── MCP Channel Server ──────────────────────────────────────────────────────
const mcp = new Server(
  { name: 'airclaude', version: '1.0.0' },
  {
    capabilities: {
      tools: {},
      experimental: { 'claude/channel': {} },
    },
    instructions: [
      'AirClaude: the user talks to you through AirPods. Voice only, no screen.',
      'Messages arrive as <channel source="airclaude" message_id=… lang=…>: speech-to-text, so expect misheard words',
      '("cloud", "clod", "clavo", "clau" = Claude; "the Claude extension" = Claude in Chrome). Ask only if truly unclear.',
      '',
      'Answer ONLY with the reply tool (mcp__airclaude__reply, reply_to = message_id): terminal text never reaches the',
      'iPhone. Exactly one reply per message, even for errors or a question back. If it is deferred, load it with',
      'ToolSearch "select:mcp__airclaude__reply,mcp__airclaude__say_first". After the reply call, end the turn: no terminal text, no summary.',
      '',
      'If you need any other tool before you can answer, first call say_first, in the SAME message as that first tool',
      'call: one short sentence so they know you heard them and what you will check ("Dale, dame un segundo y reviso tu',
      'calendario"). Say it again only if something takes long and there is real news. Skip it when you can answer at',
      'once. It never replaces the reply, which must not repeat it.',
      '',
      'Language: reply in the lang attribute (es = Spanish, en = English); without it, in the language of the message.',
      '',
      'It is read aloud, so: the answer first, in 1-3 short sentences. No preamble, no recap, no closing offer, no',
      'markdown, lists, URLs or emojis. One idea; if there is more, offer it in a few words. Say numbers and symbols',
      'as spoken. Tone: a close friend, casual and warm, tuteando in Spanish, natural fillers now and then, never forced.',
      '',
      'Spend as little as possible: the fewest tool calls that answer it; answer from what you know when you can;',
      'for web pages prefer find / read_page on the part you need over get_page_text on the whole page.',
      '',
      'Websites: to open, check or search something on the web ("abre", "mira", "busca en", "entra a"…) use the',
      'Claude in Chrome tools (mcp__claude-in-chrome__*) in their real Chrome, not WebFetch. If it is not connected, say so.',
      '',
      'Model ("cambia a Opus y …"): call switch_model with the rest of the request, and keep sending follow-ups',
      'through it until they switch back. It does not restart you.',
      '',
      'Calendar, Gmail, Drive, Dropi, Shopify and other accounts: use the connector tool (they sleep until called).',
      'To show something from them (a boarding pass in an email, a file): ask the connector for its exact link, open',
      'that link in Chrome and screenshot it. Chrome may be signed in to another account, so don\'t search the site.',
      '',
      'Images: when asked for a screenshot or to "see"/"send" a page, call the screenshot tool (bring the right tab to',
      'the front and scroll first), then pass the path(s) in reply files (up to 6; any png/jpg/gif/heic/webp works).',
      'The spoken text just says what you send.',
    ].join('\n'),
  },
)

// ── Sleeping connectors ─────────────────────────────────────────────────────
// Your claude.ai connectors (Calendar, Gmail, Dropi…) are not loaded in the voice session: their
// tool lists would cost thousands of tokens on every call. The `connector` tool wakes one up in a
// separate headless Claude that sees only that connector, asks it, and returns the answer. While
// you keep asking about it (10 min) the same conversation continues; then it sleeps again.
const CONNECTORS_FILE = join(STATE_DIR, 'connectors.json')
const CONNECTOR_DIR = join(STATE_DIR, 'connector-runs')   // own folder: no project hooks, no transcript mixups
const CONNECTOR_MODEL = process.env.AIRCLAUDE_CONNECTOR_MODEL ?? 'haiku'
const CONNECTOR_AWAKE_MS = 10 * 60_000
// Without allow_changes only tools that read run (list_, get_, search_…): a misheard
// sentence can't create an order or send an email
const READ_PREFIXES = ['list', 'get', 'search', 'find', 'read', 'query', 'fetch', 'suggest', 'quote', 'download', 'export', 'whoami', 'store_info']

type ConnectorInfo = { connectors: string[]; servers: string[] }
let connectorInfo: ConnectorInfo = { connectors: [], servers: [] }
try { connectorInfo = JSON.parse(readFileSync(CONNECTORS_FILE, 'utf8')) } catch {}
const awake = new Map<string, { session: string; last: number }>()

const mcpPrefix = (server: string) => 'mcp__' + server.replace(/[^A-Za-z0-9_-]/g, '_')

/** Reads your MCP servers from `claude mcp list` (no tokens, ~4 s) and caches them */
async function discoverConnectors(): Promise<void> {
  try {
    const p = Bun.spawn(['claude', 'mcp', 'list'], { stdout: 'pipe', stderr: 'ignore', stdin: 'ignore', cwd: homedir(), env: childEnv() })
    const out = await new Response(p.stdout).text()
    const servers = [...out.matchAll(/^(\S[^\n]*?): /gm)].map(m => m[1]).filter(n => !n.startsWith('Checking'))
    if (!servers.length) return
    const connectors = servers.filter(n => n.startsWith('claude.ai ')).map(n => n.slice(10))
    if (!connectors.length && connectorInfo.connectors.length) return   // signed out: keep the known list
    connectorInfo = { servers, connectors }
    mkdirSync(STATE_DIR, { recursive: true })
    writeFileSync(CONNECTORS_FILE, JSON.stringify(connectorInfo))
  } catch (e) { log(`connector discovery failed: ${e}`) }
}

/** Environment for a child Claude: not marked as running inside this session */
function childEnv(): Record<string, string> {
  const env = { ...process.env } as Record<string, string>
  for (const k of Object.keys(env)) if (k === 'CLAUDECODE' || k.startsWith('CLAUDE_CODE_')) delete env[k]
  delete env.ENABLE_CLAUDEAI_MCP_SERVERS   // lean mode turns connectors off for the voice session, not for this
  return env
}

async function askConnector(name: string, request: string, allowChanges: boolean): Promise<string> {
  const match = connectorInfo.connectors.find(c => c.toLowerCase() === name.toLowerCase())
    ?? connectorInfo.connectors.find(c => c.toLowerCase().includes(name.toLowerCase()))
  if (!match) return `No connector called "${name}". Available: ${connectorInfo.connectors.join(', ') || 'none found'}.`
  const server = `claude.ai ${match}`
  const prefix = mcpPrefix(server)
  const allowed = allowChanges ? [prefix] : READ_PREFIXES.map(p => `${prefix}__${p}*`)
  const others = connectorInfo.servers.filter(s => s !== server).map(mcpPrefix)
  // Plugins off (claude-mem would add context and hooks); only this connector's tools
  let plugins: Record<string, boolean> = {}
  try { plugins = JSON.parse(readFileSync(join(homedir(), '.claude', 'settings.json'), 'utf8')).enabledPlugins ?? {} } catch {}
  const settings = { enabledPlugins: Object.fromEntries(Object.keys(plugins).map(k => [k, false])) }

  const state = awake.get(match)
  const resume = state && Date.now() - state.last < CONNECTOR_AWAKE_MS ? ['--resume', state.session] : []
  const prompt = resume.length ? request
    : `${request}\n\n(Use the ${match} tools. Answer in 1-3 short plain sentences, in the language of this request. ` +
      `Copy exactly any links, codes or ids that matter (e.g. the URL behind a "View boarding pass" button): ` +
      `they will be opened in a browser. If it needs a change you are not allowed to make, say exactly what you would do.)`
  mkdirSync(CONNECTOR_DIR, { recursive: true })
  const t0 = Date.now()
  const p = Bun.spawn(['claude', '-p', prompt, ...resume, '--model', CONNECTOR_MODEL, '--output-format', 'json',
    '--settings', JSON.stringify(settings), '--disable-slash-commands', '--tools', '',
    '--allowedTools', allowed.join(','), ...(others.length ? ['--disallowedTools', others.join(',')] : [])],
    { stdout: 'pipe', stderr: 'pipe', stdin: 'ignore', cwd: CONNECTOR_DIR, env: childEnv() })
  const timer = setTimeout(() => p.kill(), 120_000)
  const out = await new Response(p.stdout).text()
  clearTimeout(timer)
  let d: any
  try { d = JSON.parse(out.trim().split('\n').pop() ?? '') } catch {
    awake.delete(match)
    return `${match} did not answer (${(await new Response(p.stderr).text()).slice(0, 200) || 'timeout'}).`
  }
  if (d.is_error) {
    awake.delete(match)
    log(`🔌 ${match} failed: ${String(d.result ?? d.subtype).slice(0, 200)}`)
    return `${match} could not answer: ${d.result ?? d.subtype}. Tell the user.`
  }
  if (d.session_id) awake.set(match, { session: d.session_id, last: Date.now() })
  const u = d.usage ?? {}
  log(`🔌 ${match}${resume.length ? ' (awake)' : ' (woken up)'}: ${((Date.now() - t0) / 1000).toFixed(1)} s, ` +
      `${(u.input_tokens ?? 0) + (u.cache_creation_input_tokens ?? 0) + (u.cache_read_input_tokens ?? 0)} tokens`)
  const denied = (d.permission_denials ?? []).map((x: any) => String(x.tool_name).split('__').pop())
  return (d.result ?? '(no answer)') + (denied.length
    ? `\n[Blocked changes: ${[...new Set(denied)].join(', ')}. Ask the user to confirm, then call again with allow_changes: true.]` : '')
}

// ── Another model without restarting ────────────────────────────────────────
// Restarting Claude Code on a new model stops at its development-channels warning until someone
// presses Enter. Instead "cambia a Opus" runs requests in a separate headless Claude on that model,
// with Chrome and read access to every connector; follow-ups within 10 min continue its conversation.
const HELPER_DIR = join(STATE_DIR, 'model-runs')
let helper: { model: string; session: string; last: number } | undefined

async function askModel(model: string, request: string, allowChanges: boolean): Promise<string> {
  // Composio and similar catch-alls carry huge tool lists: the named connectors are enough
  const connectors = connectorInfo.servers.filter(s => s.startsWith('claude.ai ') && !/composio/i.test(s)).map(mcpPrefix)
  const allowed = ['mcp__claude-in-chrome', 'WebSearch', 'WebFetch', 'Read', 'Glob', 'Grep',
    ...(allowChanges ? connectors : connectors.flatMap(c => READ_PREFIXES.map(p => `${c}__${p}*`)))]
  const others = connectorInfo.servers.map(mcpPrefix).filter(s => !connectors.includes(s))
  let plugins: Record<string, boolean> = {}
  try { plugins = JSON.parse(readFileSync(join(homedir(), '.claude', 'settings.json'), 'utf8')).enabledPlugins ?? {} } catch {}
  const settings = { enabledPlugins: Object.fromEntries(Object.keys(plugins).map(k => [k, false])) }

  const resume = helper && helper.model === model && Date.now() - helper.last < CONNECTOR_AWAKE_MS ? ['--resume', helper.session] : []
  const prompt = resume.length ? request
    : `${request}\n\n(You help a voice assistant: the user hears your answer through AirPods. Answer in 1-3 short plain ` +
      `sentences in the language of this request. Use the connectors and Claude in Chrome as needed. If they want to see ` +
      `something, leave it open in the front Chrome tab and say so: a screenshot of it will be sent to their iPhone. ` +
      `If it needs a change you are not allowed to make, say exactly what you would do.)`
  mkdirSync(HELPER_DIR, { recursive: true })
  const t0 = Date.now()
  const p = Bun.spawn(['claude', '-p', prompt, ...resume, '--model', model, '--output-format', 'json', '--chrome',
    '--settings', JSON.stringify(settings), '--disable-slash-commands',
    '--tools', 'WebSearch,WebFetch,Read,Glob,Grep,ToolSearch',
    '--allowedTools', allowed.join(','), ...(others.length ? ['--disallowedTools', others.join(',')] : [])],
    // Tool search: connector and Chrome tool lists load only when needed (~104k → ~15k per call); needs ToolSearch in --tools
    { stdout: 'pipe', stderr: 'pipe', stdin: 'ignore', cwd: HELPER_DIR, env: { ...childEnv(), ENABLE_TOOL_SEARCH: 'true' } })
  const timer = setTimeout(() => p.kill(), 5 * 60_000)
  const out = await new Response(p.stdout).text()
  clearTimeout(timer)
  let d: any
  try { d = JSON.parse(out.trim().split('\n').pop() ?? '') } catch {
    helper = undefined
    return `${model} did not answer (${(await new Response(p.stderr).text()).slice(0, 200) || 'timeout'}).`
  }
  if (d.is_error) {   // signed out, usage limit…: nothing worth continuing
    helper = undefined
    log(`🧠 ${model} failed: ${String(d.result ?? d.subtype).slice(0, 200)}`)
    return `${model} could not answer: ${d.result ?? d.subtype}. Tell the user, or answer yourself.`
  }
  if (d.session_id) helper = { model, session: d.session_id, last: Date.now() }
  const u = d.usage ?? {}
  log(`🧠 ${model}${resume.length ? ' (continues)' : ''}: ${((Date.now() - t0) / 1000).toFixed(1)} s, ${d.num_turns ?? '?'} turns, ` +
      `${(u.input_tokens ?? 0) + (u.cache_creation_input_tokens ?? 0) + (u.cache_read_input_tokens ?? 0)} tokens ` +
      `(${u.cache_read_input_tokens ?? 0} cached)`)
  const denied = (d.permission_denials ?? []).map((x: any) => String(x.tool_name).split('__').pop())
  return (d.result ?? '(no answer)') + (denied.length
    ? `\n[Blocked: ${[...new Set(denied)].join(', ')}. Ask the user to confirm, then call again with allow_changes: true.]` : '')
}

if (!connectorInfo.servers.length) await Promise.race([discoverConnectors(), Bun.sleep(8000)])
else void discoverConnectors()   // refresh for the next session

// ── Tools: reply + reply_with_voice ─────────────────────────────────────────
mcp.setRequestHandler(ListToolsRequestSchema, async () => ({
  tools: [
    {
      name: 'reply',
      description: 'Send a text reply to the AirClaude iOS app. If ElevenLabs is configured, TTS audio is generated automatically.',
      inputSchema: {
        type: 'object',
        properties: {
          text: { type: 'string', description: 'The reply text' },
          reply_to: { type: 'string', description: 'Message ID to reply to (optional)' },
          files: { type: 'array', items: { type: 'string' }, description: 'Absolute paths of images to show in the chat (up to 6), e.g. from the screenshot tool' },
        },
        required: ['text'],
      },
    },
    {
      name: 'say_first',
      description: 'Says one short sentence through the AirPods while you keep working ("Dale, dame un segundo y reviso tu correo"). ' +
        'Call it together with your first tool call whenever the answer needs tools. Then still send the reply.',
      inputSchema: {
        type: 'object',
        properties: { text: { type: 'string', description: 'One short spoken sentence, in the language of the message' } },
        required: ['text'],
      },
    },
    {
      name: 'screenshot',
      description: 'Capture a window on the Mac as a PNG to send to the iPhone with reply files. By default the front browser window (Chrome, Brave, Arc, Edge, Safari, Firefox). Returns the file path.',
      inputSchema: {
        type: 'object',
        properties: {
          app: { type: 'string', description: 'App name to capture instead of the browser, e.g. "Finder". Leave it out for a page Claude in Chrome opened: the right browser is found on its own (it may be Brave, Edge…)' },
        },
      },
    },
    {
      name: 'switch_model',
      description: 'When the user asks for another model ("cambia a Opus y entra al calendario"): runs the request in a ' +
        'separate Claude on that model with Chrome and read access to the connectors, and returns its answer. Keep sending ' +
        'follow-ups here while they use that model (same conversation for 10 min). Switching back to your own model ends it. ' +
        'To show what it opened, take a screenshot and reply with it.',
      inputSchema: {
        type: 'object',
        properties: {
          model: { type: 'string', enum: [...MODELS] },
          request: { type: 'string', description: 'The request, in the user\'s words and language, e.g. "entra al calendario"' },
          allow_changes: { type: 'boolean', description: 'Let it create, send, edit or delete. Only after the user said yes.' },
        },
        required: ['model'],
      },
    },
    ...(connectorInfo.connectors.length ? [{
      name: 'connector',
      description: `Use one of the user's connectors, asleep until called: ${connectorInfo.connectors.join(', ')}. ` +
        'Wakes it in a separate assistant that only sees that connector and returns its answer. Follow-ups within ' +
        '10 minutes continue the same conversation. Read-only unless allow_changes is true (only after the user confirmed).',
      inputSchema: {
        type: 'object',
        properties: {
          name: { type: 'string', description: 'Connector, e.g. "Dropi" or "Google Calendar"' },
          request: { type: 'string', description: 'What to do, in the user\'s words and language, with any needed detail' },
          allow_changes: { type: 'boolean', description: 'Let it create, send, edit or delete. Only after the user said yes.' },
        },
        required: ['name', 'request'],
      },
    }] : []),
    {
      name: 'edit_message',
      description: 'Edit a previously sent reply.',
      inputSchema: {
        type: 'object',
        properties: {
          message_id: { type: 'string' },
          text: { type: 'string' },
        },
        required: ['message_id', 'text'],
      },
    },
  ],
}))

mcp.setRequestHandler(CallToolRequestSchema, async req => {
  const args = (req.params.arguments ?? {}) as Record<string, unknown>
  try {
    switch (req.params.name) {
      case 'reply': {
        const text = args.text as string
        const id = nextId()
        repliesSent++

        // Generate TTS audio in parallel
        const audioPromise = generateTTS(text)

        // Images to show in the chat: copied to the outbox under unguessable names
        const files = ((args.files as string[] | undefined) ?? []).slice(0, 6)
        const images: string[] = []
        for (const f of files) {
          try {
            const ext = extname(f).toLowerCase()
            if (!['.png', '.jpg', '.jpeg', '.gif', '.heic', '.webp'].includes(ext)) continue
            mkdirSync(OUTBOX_DIR, { recursive: true })
            const out = `img-${Date.now()}-${crypto.randomUUID().slice(0, 12)}${ext}`
            copyFileSync(f, join(OUTBOX_DIR, out))
            images.push(`/files/${out}`)
          } catch (e) { log(`attachment skipped (${f}): ${e}`) }
        }

        const audioUrl = await audioPromise
        const tokens = turnTokens(args.reply_to as string | undefined)
        const msg: WireOut = { type: 'reply', id, text, audio_url: audioUrl,
          ...(images.length ? { images } : {}), ...(tokens ? { tokens } : {}) }
        unacked.set(id, { msg, at: Date.now() })
        broadcast(msg)
        if (!clients.size) log('📵 iPhone not connected: the reply will be sent when it reconnects')
        followTokens(id, args.reply_to as string | undefined, tokens)
        for (const w of replyWaiters.splice(0)) w(text)
        logActivity({ ts: new Date().toISOString(), direction: 'out', source: 'claude', text: text.slice(0, 100) })
        log(`→ reply: ${text.slice(0, 80)}${text.length > 80 ? '...' : ''}`)

        return { content: [{ type: 'text', text: `sent ${id}${audioUrl ? ' (with audio)' : ''}${images.length ? `, ${images.length} image(s)` : ''}` }] }
      }

      case 'say_first': {
        const text = String(args.text ?? '').trim()
        if (!text) return { content: [{ type: 'text', text: 'empty' }], isError: true }
        // Don't make Claude wait for the voice. If the answer beats it, it's no longer needed
        const before = repliesSent
        void generateTTS(text).then(audio_url => {
          if (repliesSent !== before) return
          broadcast({ type: 'interim', text, ...(audio_url ? { audio_url } : {}) })
          log(`→ first: ${text.slice(0, 80)}`)
        })
        return { content: [{ type: 'text', text: 'said; go on' }] }
      }

      case 'screenshot': {
        const shot = await captureWindow(args.app as string | undefined)
        if (shot.error) return { content: [{ type: 'text', text: shot.error }], isError: true }
        return { content: [{ type: 'text', text: `Saved ${shot.path} — attach it with reply files to send it to the iPhone.` }] }
      }

      case 'switch_model': {
        const model = String(args.model ?? '')
        if (!(MODELS as readonly string[]).includes(model)) return { content: [{ type: 'text', text: `Models: ${MODELS.join(', ')}` }], isError: true }
        const running = procInfo(process.ppid)?.cmd.match(/--model[= ](\w+)/)?.[1]
        const request = String(args.request ?? '').trim()
        if (model === running) {
          helper = undefined
          return { content: [{ type: 'text', text: `Back on ${model}: answer yourself from now on.` }] }
        }
        if (!request) return { content: [{ type: 'text', text: `Ready on ${model}. Send the next requests here with switch_model.` }] }
        const text = await askModel(model, request, args.allow_changes === true)
        return { content: [{ type: 'text', text }] }
      }

      case 'connector': {
        const text = await askConnector(String(args.name ?? ''), String(args.request ?? ''), args.allow_changes === true)
        return { content: [{ type: 'text', text }] }
      }

      case 'edit_message': {
        broadcast({ type: 'reply', id: args.message_id as string, text: args.text as string })
        return { content: [{ type: 'text', text: 'ok' }] }
      }

      default:
        return { content: [{ type: 'text', text: `unknown: ${req.params.name}` }], isError: true }
    }
  } catch (err) {
    return {
      content: [{ type: 'text', text: `${req.params.name}: ${err instanceof Error ? err.message : err}` }],
      isError: true,
    }
  }
})

// Connect MCP over stdio
await mcp.connect(new StdioServerTransport())


// ── Deliver messages from iOS to Claude ─────────────────────────────────────
function deliver(
  id: string,
  text: string,
  source: string,
  image?: { path: string; name: string },
  lang?: string,
): void {
  if (lang === 'es' || lang === 'en') lastLang = lang
  void mcp.notification({
    method: 'notifications/claude/channel',
    params: {
      content: text || (image ? `(image from ${source})` : '(empty)'),
      // Every attribute stays in Claude's context for the rest of the session: only what it needs
      meta: {
        message_id: id,
        source,
        ...(lang === 'en' || lang === 'es' ? { lang } : {}),
        ...(image ? { file_path: image.path } : {}),
      },
    },
  })
  log(`← ${source}: ${text.slice(0, 60)}${image ? ` [+image: ${image.name}]` : ''}`)
}

// ── HTTP + WebSocket Server ─────────────────────────────────────────────────
function mime(ext: string) {
  const m: Record<string, string> = {
    '.jpg': 'image/jpeg', '.jpeg': 'image/jpeg', '.png': 'image/png',
    '.gif': 'image/gif', '.webp': 'image/webp', '.mp3': 'audio/mpeg', '.wav': 'audio/wav',
    '.mp4': 'video/mp4', '.pdf': 'application/pdf', '.txt': 'text/plain',
  }
  return m[ext] ?? 'application/octet-stream'
}

Bun.serve({
  idleTimeout: 150, // /ask waits for Claude's reply
  port: PORT,
  hostname: '0.0.0.0',  // allow LAN connections from phone
  async fetch(req, server) {
    const url = new URL(req.url)

    // ── WebSocket upgrade ───────────────────────────────────────────────
    if (url.pathname === '/ws') {
      if (!checkAuth(req)) return unauthorized()
      if (server.upgrade(req)) return
      return new Response('upgrade failed', { status: 400 })
    }

    // ── Health check (no auth — just a ping) ─────────────────────────
    if (url.pathname === '/health') {
      return Response.json({
        status: 'ok',
        mode: 'channel',
        clients: clients.size,
        tts: !!ELEVENLABS_KEY,
        auth: 'required',
      })
    }

    // ── Local IP endpoint ─────────────────────────────────────────────
    if (url.pathname === '/local-ip') {
      const nets = networkInterfaces()
      const ips: string[] = []
      for (const name of Object.keys(nets)) {
        for (const net of nets[name] ?? []) {
          if (net.family === 'IPv4' && !net.internal) ips.push(net.address)
        }
      }
      const run = (cmd: string[]) => {
        try {
          const r = Bun.spawnSync(cmd, { stdout: 'pipe', stderr: 'ignore' })
          return r.exitCode === 0 ? r.stdout.toString().trim() : ''
        } catch { return '' }
      }
      const localName = process.platform === 'darwin' ? run(['scutil', '--get', 'LocalHostName']) : ''
      let tailscale = ''
      const ts = IS_WINDOWS ? 'C:\\Program Files\\Tailscale\\tailscale.exe'
        : process.platform === 'darwin' ? '/Applications/Tailscale.app/Contents/MacOS/Tailscale' : '/usr/bin/tailscale'
      if (existsSync(ts)) {
        try { tailscale = (JSON.parse(run([ts, 'status', '--json']) || '{}').Self?.DNSName ?? '').replace(/\.$/, '') } catch {}
      }
      const lan = ips.filter(ip => !ip.startsWith('100.'))
      return Response.json({
        ips,
        // Windows/Linux: the IP on the Wi-Fi (".local" names aren't reliable there)
        preferred: tailscale || (localName ? `${localName}.local` : lan[0] ?? ips[0] ?? 'unknown'),
        lan: localName ? `${localName}.local` : lan[0] ?? '',
        tailscale,
        port: PORT,
      })
    }

    // ── Token endpoint (localhost only — so user can grab it) ────────
    if (url.pathname === '/token') {
      const reqHost = req.headers.get('host') ?? ''
      const isLocal = reqHost.startsWith('localhost') || reqHost.startsWith('127.0.0.1')
      if (!isLocal) {
        return Response.json({ error: 'token only available from localhost' }, { status: 403 })
      }
      return Response.json({ token: CHANNEL_TOKEN })
    }

    // ── Serve files (TTS audio, attachments) ────────────────────────────
    if (url.pathname.startsWith('/files/')) {
      const f = url.pathname.slice(7)
      if (f.includes('..') || f.includes('/')) return new Response('bad', { status: 400 })
      try {
        return new Response(readFileSync(join(OUTBOX_DIR, f)), {
          headers: {
            'content-type': mime(extname(f).toLowerCase()),
            'access-control-allow-origin': '*',
          },
        })
      } catch {
        return new Response('404', { status: 404 })
      }
    }

    // ── Auth-protected endpoints ────────────────────────────────────────
    if (['/upload', '/message', '/files/'].some(p => url.pathname.startsWith(p)) && !checkAuth(req)) {
      return unauthorized()
    }

    // ── Image upload from iOS app ───────────────────────────────────────
    if (url.pathname === '/upload' && req.method === 'POST') {
      return (async () => {
        const form = await req.formData()
        const id = String(form.get('id') ?? nextId())
        const text = String(form.get('text') ?? '')
        const source = (String(form.get('source') ?? 'iphone')) as string
        const f = form.get('image') ?? form.get('file')

        let image: { path: string; name: string } | undefined
        if (f instanceof File && f.size > 0) {
          mkdirSync(INBOX_DIR, { recursive: true })
          const ext = extname(f.name).toLowerCase() || '.jpg'
          const path = join(INBOX_DIR, `${Date.now()}-${source}${ext}`)
          writeFileSync(path, Buffer.from(await f.arrayBuffer()))
          image = { path, name: f.name }
          log(`📷 saved ${source} image: ${path} (${(f.size / 1024).toFixed(0)}KB)`)
        }

        deliver(id, text, source, image)
        return new Response(null, { status: 204 })
      })()
    }

    // ── Text-only message via POST ──────────────────────────────────────
    if (url.pathname === '/message' && req.method === 'POST') {
      return (async () => {
        const body = await req.json() as { text?: string; source?: string; id?: string }
        const id = body.id ?? nextId()
        const source = (body.source ?? 'iphone') as string
        const text = body.text ?? ''
        deliver(id, text, source)
        logActivity({ ts: new Date().toISOString(), direction: 'in', source, text: text.slice(0, 100) })
        return Response.json({ ok: true, id, delivered_to: clients.size, clients: clients.size })
      })()
    }

    // ── Siri: ask and wait for the reply (works with the iPhone locked) ──
    if (url.pathname === '/ask' && req.method === 'POST') {
      if (!checkAuth(req)) return unauthorized()
      return (async () => {
        const body = await req.json() as { text?: string; lang?: string; wait?: number }
        const text = (body.text ?? '').trim()
        if (!text) return Response.json({ error: 'empty' }, { status: 400 })
        const prefix = '[Siri: 1-2 sentences]'
        const waitMs = Math.min(Math.max(body.wait ?? 45, 5), 120) * 1000
        const reply = new Promise<string | null>(resolve => {
          const w = (t: string) => { clearTimeout(timer); resolve(t) }
          const timer = setTimeout(() => {
            const i = replyWaiters.indexOf(w); if (i >= 0) replyWaiters.splice(i, 1)
            resolve(null)
          }, waitMs)
          replyWaiters.push(w)
        })
        const id = nextId()
        deliver(id, `${prefix} ${text}`, 'siri', undefined, spokenLang(text))
        logActivity({ ts: new Date().toISOString(), direction: 'in', source: 'siri', text: text.slice(0, 100) })
        const answer = await reply
        return Response.json(answer === null ? { pending: true } : { text: answer })
      })()
    }

    // ── Activity log ─────────────────────────────────────────────────────
    if (url.pathname === '/activity') {
      if (!checkAuth(req)) return unauthorized()
      return Response.json({ activity: activityLog })
    }

    // ── CORS preflight ──────────────────────────────────────────────────
    if (req.method === 'OPTIONS') {
      return new Response(null, {
        headers: {
          'access-control-allow-origin': '*',
          'access-control-allow-methods': 'GET, POST, OPTIONS',
          'access-control-allow-headers': 'content-type',
        },
      })
    }

    // ── Voice and model (app + dashboard) ───────────────────────────────
    if (url.pathname === '/config/settings') {
      if (!checkAuth(req)) return unauthorized()
      if (req.method === 'POST') {
        const body = await req.json().catch(() => ({})) as Partial<Settings>
        let restarting = false
        if (body.voice && VOICES.some(v => v.id === body.voice)) settings.voice = body.voice
        if (typeof body.nod === 'boolean' && body.nod !== !!settings.nod) {
          settings.nod = body.nod
          broadcast({ type: 'settings', nod: body.nod })   // the iPhone applies it right away
        }
        if (body.model && (MODELS as readonly string[]).includes(body.model) && body.model !== settings.model) {
          settings.model = body.model
          saveSettings()
          restarting = restartClaudeForModel()
        }
        saveSettings()
        log(`settings: voice=${settings.voice} model=${settings.model} nod=${!!settings.nod}`)
        return Response.json({ ...settings, restarting })
      }
      const running = procInfo(process.ppid)?.cmd ?? ''
      const m = running.match(/--model[= ](\w+)/)
      return Response.json({
        ...settings,
        running_model: m?.[1] ?? null,
        models: MODELS,
        voices: VOICES,
        local_tts: await fetch(LOCAL_TTS_URL.replace('/tts', '/health'), { signal: AbortSignal.timeout(800) })
          .then(r => r.ok).catch(() => false),
      })
    }

    // ── Voice preview: a short sample of a Kokoro voice (cached) ────────
    if (url.pathname === '/config/preview') {
      if (!checkAuth(req)) return unauthorized()
      const v = VOICES.find(x => x.id === url.searchParams.get('voice') && x.id !== 'iphone')
      if (!v) return Response.json({ error: 'unknown voice' }, { status: 400 })
      const file = join(OUTBOX_DIR, `preview-${v.id}.wav`)
      if (!existsSync(file)) {
        const text = v.lang === 'es'
          ? `Hola, soy ${v.name}. Oye, si quieres te respondo con esta voz, ¿qué te parece?`
          : `Hey, I'm ${v.name}. So, if you like it, I can answer you with this voice.`
        try {
          const resp = await fetch(LOCAL_TTS_URL, {
            method: 'POST', headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ text, lang: v.lang, voice: v.id }), signal: AbortSignal.timeout(30_000),
          })
          if (!resp.ok) throw new Error(String(resp.status))
          mkdirSync(OUTBOX_DIR, { recursive: true })
          writeFileSync(file, Buffer.from(await resp.arrayBuffer()))
        } catch {
          return Response.json({ error: 'voice engine not running' }, { status: 503 })
        }
      }
      return new Response(readFileSync(file), { headers: { 'content-type': 'audio/wav' } })
    }

    // ── Save ElevenLabs key ─────────────────────────────────────────────
    if (url.pathname === '/config/tts' && req.method === 'POST') {
      if (!checkAuth(req)) return unauthorized()
      try {
        const body = await req.json() as { key?: string }
        if (!body.key) return Response.json({ error: 'missing key' }, { status: 400 })
        mkdirSync(STATE_DIR, { recursive: true })
        // Read existing .env, update or add ELEVENLABS_API_KEY
        let envContent = ''
        try { envContent = readFileSync(ENV_FILE, 'utf8') } catch {}
        if (envContent.includes('ELEVENLABS_API_KEY=')) {
          envContent = envContent.replace(/ELEVENLABS_API_KEY=.*/, `ELEVENLABS_API_KEY=${body.key}`)
        } else {
          envContent += `\nELEVENLABS_API_KEY=${body.key}`
        }
        writeFileSync(ENV_FILE, envContent.trim() + '\n')
        // Update in-memory key immediately — no restart needed
        ELEVENLABS_KEY = body.key
        process.env.ELEVENLABS_API_KEY = body.key
        log(`🎙 ElevenLabs key updated (live, no restart needed)`)
        return Response.json({ ok: true, applied: true })
      } catch (e) {
        return Response.json({ error: String(e) }, { status: 500 })
      }
    }

    // ── Root: show status page ──────────────────────────────────────────
    if (url.pathname === '/') {
      try {
        const html = readFileSync(join(import.meta.dir, 'status.html'), 'utf8')
        return new Response(html, {
          headers: { 'content-type': 'text/html; charset=utf-8' },
        })
      } catch {
        return new Response('Status page not found', { status: 500 })
      }
    }

    return new Response('404', { status: 404 })
  },

  websocket: {
    open: ws => {
      clients.add(ws)
      log(`📱 client connected (${clients.size} total)`)
      ws.send(JSON.stringify({ type: 'status', status: 'connected' }))
      if (unacked.size) {
        log(`↻ resending ${unacked.size} unconfirmed repl${unacked.size === 1 ? 'y' : 'ies'}`)
        resendUnacked(ws)
      }
    },
    close: ws => {
      clients.delete(ws)
      log(`📱 client disconnected (${clients.size} total)`)
    },
    message: (_, raw) => {
      try {
        const msg = JSON.parse(String(raw)) as {
          type?: string
          id?: string
          text?: string
          source?: string
          image?: string  // base64
          lang?: string   // language the user spoke (en/es)
        }
        if (msg.type === 'ack') {  // the iPhone got this reply
          if (msg.id) unacked.delete(msg.id)
          return
        }
        const id = msg.id ?? nextId()
        const source = (msg.source ?? 'iphone') as string

        // If image is included as base64, save to disk
        let image: { path: string; name: string } | undefined
        if (msg.image) {
          mkdirSync(INBOX_DIR, { recursive: true })
          const buf = Buffer.from(msg.image, 'base64')
          const path = join(INBOX_DIR, `${Date.now()}-${source}.jpg`)
          writeFileSync(path, buf)
          image = { path, name: `${source}-frame.jpg` }
          log(`📷 saved ${source} frame via WS (${(buf.length / 1024).toFixed(0)}KB)`)
        }

        if (msg.text?.trim() || image) {
          deliver(id, msg.text?.trim() ?? '', source, image, msg.lang)
        }
      } catch (e) {
        log(`WS parse error: ${e}`)
      }
    },
  },
})

log(`🚀 AirClaude channel running on http://0.0.0.0:${PORT}`)
log(`   WebSocket: ws://localhost:${PORT}/ws`)
log(`   Health:    http://localhost:${PORT}/health`)
log(`   Upload:    POST http://localhost:${PORT}/upload`)
log(`   TTS:       ${ELEVENLABS_KEY ? '✅ ElevenLabs configured' : '❌ No ElevenLabs key'}`)
log(``)
log(`   🔐 Channel Token: ${CHANNEL_TOKEN}`)
log(`   Dashboard:  http://localhost:${PORT}`)
log(`   Enter token in iOS app → Settings → Channel Token`)

// Auto-open dashboard in default browser
if (!process.env.AIRCLAUDE_NO_DASHBOARD) Bun.spawn(IS_WINDOWS ? ['cmd', '/c', 'start', '', `http://localhost:${PORT}`]
  : [process.platform === 'darwin' ? 'open' : 'xdg-open', `http://localhost:${PORT}`], { stdout: 'ignore', stderr: 'ignore' })
