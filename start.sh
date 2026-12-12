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

# -i: no idle sleep; -s: no sleep while plugged in
exec caffeinate -is claude --dangerously-load-development-channels "server:airclaude"
