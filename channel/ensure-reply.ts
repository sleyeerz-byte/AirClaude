#!/usr/bin/env bun
// Claude Code "Stop" hook: if a message from the iPhone arrived this turn and Claude
// answered only in the terminal (without the reply tool), the user hears nothing.
// In that case, keep Claude going once with a reminder to send it through AirClaude.
import { readFileSync } from 'fs'

type Block = { type?: string; text?: string; name?: string }
type Entry = { type?: string; message?: { role?: string; content?: string | Block[] } }

const input = JSON.parse(readFileSync(0, 'utf8') || '{}') as {
  transcript_path?: string
  stop_hook_active?: boolean
}
// Already reminded once this turn: don't loop
if (input.stop_hook_active || !input.transcript_path) process.exit(0)

let lines: string[]
try {
  lines = readFileSync(input.transcript_path, 'utf8').trim().split('\n')
} catch {
  process.exit(0)
}

const isChannelMessage = (e: Entry) => {
  if (e.message?.role !== 'user') return false
  const c = e.message.content
  if (typeof c === 'string') return c.includes('<channel source="airclaude"')
  return (c ?? []).some(b => b.type === 'text' && b.text?.includes('<channel source="airclaude"'))
}
const isReply = (e: Entry) =>
  e.message?.role === 'assistant' &&
  Array.isArray(e.message.content) &&
  e.message.content.some(b => b.type === 'tool_use' && b.name === 'mcp__airclaude__reply')

// Walk back from the end: a reply after the latest iPhone message means it was answered
for (let i = lines.length - 1; i >= 0; i--) {
  let e: Entry
  try { e = JSON.parse(lines[i]) } catch { continue }
  if (isReply(e)) process.exit(0)
  if (isChannelMessage(e)) {
    console.log(JSON.stringify({
      decision: 'block',
      reason:
        'The AirClaude message from the iPhone was answered only in the terminal, so the user heard nothing. ' +
        'Send that same answer now with the mcp__airclaude__reply tool (load it with ToolSearch ' +
        '"select:mcp__airclaude__reply" if it is not loaded), short and in the language the user spoke.',
    }))
    process.exit(0)
  }
}
process.exit(0)
