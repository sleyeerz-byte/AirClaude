#!/bin/bash
# AirClaude — setup en el Mac. Ejecuta:  ./setup.sh
set -e
cd "$(dirname "$0")"
ROOT="$(pwd)"

ok()   { echo "  ✅ $1"; }
warn() { echo "  ⚠️  $1"; }
fail() { echo "  ❌ $1"; exit 1; }

echo ""
echo "🎧 AirClaude — setup"
echo ""

# 1. Tools
echo "1/4 Checking tools…"
[ "$(uname)" = "Darwin" ] || fail "You need a Mac."
xcode-select -p >/dev/null 2>&1 && [ -d /Applications/Xcode.app ] || fail "Install Xcode from the App Store and open it once."
ok "Xcode"

if ! command -v brew >/dev/null 2>&1; then
  fail "Homebrew is missing. Install it from https://brew.sh and run ./setup.sh again"
fi
ok "Homebrew"

command -v xcodegen >/dev/null 2>&1 || { echo "  Installing xcodegen…"; brew install xcodegen; }
ok "xcodegen"

BUN="$(command -v bun || true)"
[ -z "$BUN" ] && [ -x "$HOME/.bun/bin/bun" ] && BUN="$HOME/.bun/bin/bun"
if [ -z "$BUN" ]; then
  echo "  Installing Bun…"; brew install oven-sh/bun/bun; BUN="$(command -v bun)"
fi
ok "Bun ($BUN)"

if command -v claude >/dev/null 2>&1; then
  ok "Claude Code"
else
  warn "Claude Code is missing. Install it:  curl -fsSL https://claude.ai/install.sh | bash   then run  claude  to sign in."
fi

# 2. Channel server
echo ""
echo "2/4 Setting up the channel server…"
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
ok "Channel ready (.mcp.json)"

# 3. App signing
echo ""
echo "3/4 iPhone app signing…"
if [ ! -f ios/Local.xcconfig ]; then
  echo "  Your Team ID is in Xcode → Settings → Accounts → (your Apple ID) → Team."
  echo "  If you don't know it, leave it empty and pick it later in Xcode (Signing & Capabilities)."
  read -r -p "  Team ID: " TEAM
  read -r -p "  One word for your app identifier (e.g. your name, no spaces): " ME
  ME="$(echo "${ME:-me}" | tr -cd '[:alnum:]' | tr '[:upper:]' '[:lower:]')"
  [ -z "$ME" ] && ME="me"
  printf 'AIRCLAUDE_TEAM_ID = %s\nAIRCLAUDE_BUNDLE_ID = com.%s.airclaude\n' "$TEAM" "$ME" > ios/Local.xcconfig
fi
ok "ios/Local.xcconfig ($(grep BUNDLE ios/Local.xcconfig | cut -d= -f2 | xargs))"

# 4. Xcode project
echo ""
echo "4/4 Generating the Xcode project…"
(cd ios && xcodegen generate --quiet)
ok "ios/AirClaude.xcodeproj"

echo ""
echo "🎉 Done. Next steps:"
echo "   1. open ios/AirClaude.xcodeproj  → plug in your iPhone → pick it at the top → ▶"
echo "   2. ./start.sh   (keep that window open: it is your Claude session)"
echo "   3. In the app: ⚙️ → enter the Server, Port and Token shown by start.sh → Connect"
echo ""
