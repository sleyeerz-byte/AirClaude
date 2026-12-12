#!/bin/bash
# Arranca Claude Code con el canal de AirClaude y evita que el Mac se duerma.
cd "$(dirname "$0")" || exit 1

if [ ! -f .mcp.json ]; then
  echo "Primero ejecuta ./setup.sh"; exit 1
fi

PORT="${AIRCLAUDE_PORT:-18790}"
TOKEN_FILE="$HOME/.claude/channels/airclaude/.channel-token"

echo ""
echo "📱 Datos para la app (Ajustes):"
TS=/Applications/Tailscale.app/Contents/MacOS/Tailscale
if [ -x "$TS" ] && NAME=$("$TS" status --json 2>/dev/null | /usr/bin/python3 -c 'import sys,json; print(json.load(sys.stdin)["Self"]["DNSName"].rstrip("."))' 2>/dev/null) && [ -n "$NAME" ]; then
  echo "   Servidor: $NAME   (Tailscale: funciona con wifi y datos móviles)"
else
  echo "   Servidor: $(scutil --get LocalHostName).local   (solo en la misma wifi; instala Tailscale para datos móviles)"
fi
echo "   Puerto:   $PORT"
if [ -f "$TOKEN_FILE" ]; then
  echo "   Token:    $(cat "$TOKEN_FILE")"
else
  echo "   Token:    se crea al arrancar; míralo en http://localhost:$PORT"
fi
echo ""

# -i: no dormir por inactividad; -s: no dormir mientras esté enchufado
exec caffeinate -is claude --dangerously-load-development-channels "server:airclaude"
