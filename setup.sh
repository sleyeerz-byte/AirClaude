#!/bin/bash
# AirClaude — instalación en el Mac. Ejecuta:  ./setup.sh
set -e
cd "$(dirname "$0")"
ROOT="$(pwd)"

ok()   { echo "  ✅ $1"; }
warn() { echo "  ⚠️  $1"; }
fail() { echo "  ❌ $1"; exit 1; }

echo ""
echo "🎧 AirClaude — instalación"
echo ""

# 1. Herramientas
echo "1/4 Comprobando herramientas…"
[ "$(uname)" = "Darwin" ] || fail "Necesitas un Mac."
xcode-select -p >/dev/null 2>&1 && [ -d /Applications/Xcode.app ] || fail "Instala Xcode desde la App Store y ábrelo una vez."
ok "Xcode"

if ! command -v brew >/dev/null 2>&1; then
  fail "Falta Homebrew. Instálalo desde https://brew.sh y vuelve a ejecutar ./setup.sh"
fi
ok "Homebrew"

command -v xcodegen >/dev/null 2>&1 || { echo "  Instalando xcodegen…"; brew install xcodegen; }
ok "xcodegen"

BUN="$(command -v bun || true)"
[ -z "$BUN" ] && [ -x "$HOME/.bun/bin/bun" ] && BUN="$HOME/.bun/bin/bun"
if [ -z "$BUN" ]; then
  echo "  Instalando Bun…"; brew install oven-sh/bun/bun; BUN="$(command -v bun)"
fi
ok "Bun ($BUN)"

if command -v claude >/dev/null 2>&1; then
  ok "Claude Code"
else
  warn "Falta Claude Code. Instálalo:  curl -fsSL https://claude.ai/install.sh | bash   y luego ejecuta  claude  para iniciar sesión."
fi

# 2. Servidor del canal
echo ""
echo "2/4 Preparando el servidor del canal…"
(cd channel && "$BUN" install --no-summary)
cat > .mcp.json <<EOF
{
  "mcpServers": {
    "airclaude": {
      "command": "$BUN",
      "args": ["run", "$ROOT/channel/server.ts"]
    }
  }
}
EOF
ok "Canal listo (.mcp.json)"

# 3. Firma de la app
echo ""
echo "3/4 Firma de la app de iPhone…"
if [ ! -f ios/Local.xcconfig ]; then
  echo "  Tu Team ID está en Xcode → Settings → Accounts → (tu Apple ID) → Team."
  echo "  Si no lo sabes, deja vacío y elígelo luego en Xcode (Signing & Capabilities)."
  read -r -p "  Team ID: " TEAM
  read -r -p "  Una palabra tuya para el identificador (ej. tu nombre, sin espacios): " ME
  ME="$(echo "${ME:-yo}" | tr -cd '[:alnum:]' | tr '[:upper:]' '[:lower:]')"
  [ -z "$ME" ] && ME="yo"
  printf 'AIRCLAUDE_TEAM_ID = %s\nAIRCLAUDE_BUNDLE_ID = com.%s.airclaude\n' "$TEAM" "$ME" > ios/Local.xcconfig
fi
ok "ios/Local.xcconfig ($(grep BUNDLE ios/Local.xcconfig | cut -d= -f2 | xargs))"

# 4. Proyecto de Xcode
echo ""
echo "4/4 Generando el proyecto de Xcode…"
(cd ios && xcodegen generate --quiet)
ok "ios/AirClaude.xcodeproj"

echo ""
echo "🎉 Listo. Siguientes pasos:"
echo "   1. open ios/AirClaude.xcodeproj  → conecta tu iPhone por cable → elige tu iPhone arriba → ▶"
echo "   2. ./start.sh   (deja esa ventana abierta: es tu sesión de Claude)"
echo "   3. En la app: ⚙️ → escribe Servidor, Puerto y Token que muestra start.sh → Conectar"
echo ""
