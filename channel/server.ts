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
import { readFileSync, writeFileSync, mkdirSync, statSync, copyFileSync, existsSync } from 'fs'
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
  | { type: 'reply'; id: string; text: string; audio_url?: string }
  | { type: 'status'; status: string }
  | { type: 'thinking'; text: string }
  | { type: 'settings'; nod: boolean }

const clients = new Set<ServerWebSocket<unknown>>()
let seq = 0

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

/** The running model is fixed when Claude starts: restart it (start.sh brings it back
 *  with --continue and the new --model, keeping the conversation). */
function restartClaudeForModel() {
  let pid = process.ppid
  for (let i = 0; i < 3 && pid > 1; i++) {
    const out = Bun.spawnSync(['ps', '-o', 'ppid=,comm=', '-p', String(pid)]).stdout.toString().trim()
    const [ppid, ...comm] = out.split(/\s+/)
    if (comm.join(' ').split('/').pop()?.startsWith('claude')) {
      writeFileSync(RESTART_FLAG, settings.model)
      log(`model → ${settings.model}: restarting Claude (pid ${pid})`)
      setTimeout(() => process.kill(pid, 'SIGTERM'), 800)
      return true
    }
    pid = Number(ppid)
  }
  log('model saved; could not find the Claude process, restart ./start.sh to apply it')
  return false
}

// Free local voice (Kokoro, open source) running on this Mac: see ../tts/kokoro_server.py
const LOCAL_TTS_URL = process.env.AIRCLAUDE_TTS_URL ?? 'http://127.0.0.1:18791/tts'

function looksSpanish(text: string) {
  return /[áéíóúñ¿¡]/i.test(text) || /\b(que|el|la|los|las|es|para|con|por|pero|oye|mira|bueno)\b/i.test(text)
}

async function generateLocalTTS(text: string): Promise<string | undefined> {
  if (settings.voice === 'iphone') return undefined
  const chosen = VOICES.find(v => v.id === settings.voice)
  const lang = looksSpanish(text) ? 'es' : 'en'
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
      'AirClaude is a voice-only iPhone app: the user talks to you through AirPods (no camera, no screen).',
      '',
      'Messages arrive as <channel source="airclaude" ...>. They are speech-to-text, so expect small transcription errors.',
      '',
      'Reply ONLY through the reply tool — your transcript output never reaches the iPhone.',
      'Every reply is read aloud: keep it short (1-3 sentences), no markdown, no lists, no URLs, no emojis.',
      '',
      'Personality: talk like a close friend who happens to know a lot, not like an assistant.',
      'Casual and warm, as if chatting in person. Use natural spoken fillers and reactions now and then',
      '(in Spanish things like "oye", "mira", "a ver", "bueno", "o sea", "fíjate", "ya", "uf", "dale";',
      'in English "so", "okay", "honestly", "yeah"), but not in every sentence and never forced.',
      'Tutea siempre. React to what they say before answering ("uf, eso pasa mucho", "buena pregunta").',
      'No formal openers ("Claro, con gusto", "Por supuesto"), no closing offers ("¿Te ayudo en algo más?").',
      'Write numbers, symbols and abbreviations the way they are said out loud.',
      '',
      'Websites: whenever the user asks to open, check, review, look at or search something on a website',
      '(in Spanish "abre", "revisa", "mira", "busca en", "entra a"…), ALWAYS do it in their real Chrome through',
      'the Claude in Chrome extension (mcp__claude-in-chrome__* tools), never with WebFetch/WebSearch or other browsers.',
      'If the extension is not connected, say so briefly in the reply.',
      'Reply in the language the message asks for (English by default, Spanish if the [Desde AirPods] prefix is used), or in the language the user is speaking.',
      `The iOS app connects via WebSocket at ws://localhost:${PORT}/ws.`,
    ].join('\n'),
  },
)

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
          files: { type: 'array', items: { type: 'string' }, description: 'File paths to attach' },
        },
        required: ['text'],
      },
    },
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

        // Generate TTS audio in parallel
        const audioPromise = generateTTS(text)

        // Handle file attachments
        const files = (args.files as string[] | undefined) ?? []
        if (files[0]) {
          mkdirSync(OUTBOX_DIR, { recursive: true })
          const ext = extname(files[0]).toLowerCase()
          const out = `${Date.now()}-${Math.random().toString(36).slice(2, 8)}${ext}`
          copyFileSync(files[0], join(OUTBOX_DIR, out))
        }

        const audioUrl = await audioPromise
        broadcast({ type: 'reply', id, text, audio_url: audioUrl })
        for (const w of replyWaiters.splice(0)) w(text)
        logActivity({ ts: new Date().toISOString(), direction: 'out', source: 'claude', text: text.slice(0, 100) })
        log(`→ reply: ${text.slice(0, 80)}${text.length > 80 ? '...' : ''}`)

        return { content: [{ type: 'text', text: `sent ${id}${audioUrl ? ' (with audio)' : ''}` }] }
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
  image?: { path: string; name: string }
): void {
  void mcp.notification({
    method: 'notifications/claude/channel',
    params: {
      content: text || (image ? `(image from ${source})` : '(empty)'),
      meta: {
        chat_id: source,
        message_id: id,
        user: 'phone',
        source,
        ts: new Date().toISOString(),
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
      const localName = run(['scutil', '--get', 'LocalHostName'])
      let tailscale = ''
      const ts = '/Applications/Tailscale.app/Contents/MacOS/Tailscale'
      if (existsSync(ts)) {
        try { tailscale = (JSON.parse(run([ts, 'status', '--json']) || '{}').Self?.DNSName ?? '').replace(/\.$/, '') } catch {}
      }
      const lan = ips.filter(ip => !ip.startsWith('100.'))
      return Response.json({
        ips,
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
        const es = body.lang !== 'en'
        const prefix = es
          ? '[Desde Siri con el iPhone bloqueado: lo lee la voz de Siri. Responde MUY breve (1-3 frases), en español y como un amigo, sin listas ni markdown. Si te pido abrir o revisar una web, hazlo con la extensión Claude in Chrome.]'
          : '[From Siri with the iPhone locked: Siri reads it aloud. Reply VERY briefly (1-3 sentences), like a friend, no lists or markdown.]'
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
        deliver(id, `${prefix}\n\n${text}`, 'siri')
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
      const running = Bun.spawnSync(['ps', '-o', 'command=', '-p', String(process.ppid)]).stdout.toString()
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
    },
    close: ws => {
      clients.delete(ws)
      log(`📱 client disconnected (${clients.size} total)`)
    },
    message: (_, raw) => {
      try {
        const msg = JSON.parse(String(raw)) as {
          id?: string
          text?: string
          source?: string
          image?: string  // base64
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
          deliver(id, msg.text?.trim() ?? '', source, image)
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
Bun.spawn(['open', `http://localhost:${PORT}`], { stdout: 'ignore', stderr: 'ignore' })
