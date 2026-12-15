#!/bin/bash
# Arranca Claude Code con el canal de AirClaude y evita que el Mac se duerma.
cd "$(dirname "$0")" || exit 1

if [ ! -f .mcp.json ]; then
  echo "Run ./setup.sh first"; exit 1
fi

PORT="${AIRCLAUDE_PORT:-18790}"
TOKEN_FILE="$HOME/.claude/channels/airclaude/.channel-token"

echo ""
echo "📱 Values for the app (Settings):"
TS=/Applications/Tailscale.app/Contents/MacOS/Tailscale
if [ -x "$TS" ] && NAME=$("$TS" status --json 2>/dev/null | /usr/bin/python3 -c 'import sys,json; print(json.load(sys.stdin)["Self"]["DNSName"].rstrip("."))' 2>/dev/null) && [ -n "$NAME" ]; then
  echo "   Server:   $NAME   (Tailscale: works on Wi-Fi and mobile data)"
else
  echo "   Server:   $(scutil --get LocalHostName).local   (same Wi-Fi only; install Tailscale for mobile data)"
fi
echo "   Port:     $PORT"
if [ -f "$TOKEN_FILE" ]; then
  echo "   Token:    $(cat "$TOKEN_FILE")"
else
  echo "   Token:    created on first start; see it at http://localhost:$PORT"
fi
echo ""

# Natural free voice (Kokoro, open source) on this Mac; without it the iPhone uses its own voice
if [ -f tts/models/kokoro-v1.0.onnx ] && command -v uv >/dev/null; then
  if ! curl -s -m 1 http://127.0.0.1:18791/health >/dev/null; then
    nohup uv run --quiet tts/kokoro_server.py > "$HOME/.claude/channels/airclaude/tts.log" 2>&1 &
    echo "🗣  Kokoro voice starting (log: ~/.claude/channels/airclaude/tts.log)"
  else
    echo "🗣  Kokoro voice already running"
  fi
fi

# -i: no idle sleep; -s: no sleep while plugged in (for as long as this script runs)
caffeinate -is -w $$ &

# Claude model, chosen from the app or the dashboard (haiku / sonnet / opus; default sonnet).
# Changing it there restarts Claude here with --continue, so the conversation carries on.
STATE="$HOME/.claude/channels/airclaude"
model() {
  /usr/bin/python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("model","sonnet"))' \
    "$STATE/settings.json" 2>/dev/null || echo sonnet
}

# Lean mode (default): the voice session loads only what it uses. Without it Claude Code
# also loads every plugin, skill, connector and hook of your own setup: ~60k tokens on
# every call instead of ~22k. AIRCLAUDE_FULL=1 ./start.sh loads everything as before.
# AIRCLAUDE_EFFORT=medium (or high) thinks more before answering; low is cheaper and faster.
LEAN=()
if [ -z "$AIRCLAUDE_FULL" ]; then
  export ENABLE_CLAUDEAI_MCP_SERVERS=false
  LEAN=(--setting-sources project,local --strict-mcp-config --mcp-config .mcp.json
        --disable-slash-commands --chrome --effort "${AIRCLAUDE_EFFORT:-low}"
        --tools "Bash,Read,Edit,Write,Glob,Grep,WebSearch,WebFetch")
  echo "🪶 Lean mode: only AirClaude + Claude in Chrome (AIRCLAUDE_FULL=1 for everything)"
fi

CONTINUE=""
export AIRCLAUDE_LOOP=1   # lets the server restart Claude here on a model change
while true; do
  MODEL=$(model)
  echo "🤖 Claude model: $MODEL"
  claude $CONTINUE --model "$MODEL" "${LEAN[@]}" --dangerously-load-development-channels "server:airclaude"
  if [ -f "$STATE/.restart" ]; then
    rm -f "$STATE/.restart"
    CONTINUE="--continue"
    echo ""
    echo "🔁 Switching model, reopening Claude…"
    continue
  fi
  break
done
