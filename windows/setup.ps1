# AirClaude - setup on Windows. Run setup.cmd (double-click) or:
#   powershell -ExecutionPolicy Bypass -File windows\setup.ps1
# Plain ASCII on purpose: Windows PowerShell 5.1 misreads UTF-8 scripts without BOM.
$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root

function Ok($m)   { Write-Host "  [OK] $m" -ForegroundColor Green }
function Warn($m) { Write-Host "  [!]  $m" -ForegroundColor Yellow }
function Fail($m) { Write-Host "  [X]  $m" -ForegroundColor Red; exit 1 }
function Has($c)  { [bool](Get-Command $c -ErrorAction SilentlyContinue) }
function RefreshPath {
  $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' +
              [Environment]::GetEnvironmentVariable('Path', 'User')
  foreach ($p in @("$env:USERPROFILE\.bun\bin", "$env:USERPROFILE\.local\bin")) {
    if ((Test-Path $p) -and ($env:Path -notlike "*$p*")) { $env:Path += ";$p" }
  }
}

Write-Host ""
Write-Host "AirClaude - setup (Windows)" -ForegroundColor Cyan
Write-Host ""

# 1. Tools ------------------------------------------------------------------
Write-Host "1/4 Checking tools..."
RefreshPath
if (-not (Has git)) {
  if (Has winget) {
    Write-Host "  Installing Git for Windows (Claude Code needs it)..."
    winget install --id Git.Git -e --accept-source-agreements --accept-package-agreements
    RefreshPath
  } else { Fail "Install Git for Windows from https://git-scm.com/download/win and run setup again." }
}
Ok "Git"

if (-not (Has bun)) {
  Write-Host "  Installing Bun..."
  powershell -NoProfile -ExecutionPolicy Bypass -Command "irm bun.sh/install.ps1 | iex"
  RefreshPath
}
if (-not (Has bun)) { Fail "Bun did not install. Get it from https://bun.sh and run setup again." }
$Bun = (Get-Command bun).Source
Ok "Bun ($Bun)"

if (-not (Has uv)) {
  Write-Host "  Installing uv (runs the free Kokoro voice)..."
  powershell -NoProfile -ExecutionPolicy Bypass -Command "irm https://astral.sh/uv/install.ps1 | iex"
  RefreshPath
}
if (Has uv) { Ok "uv" } else { Warn "uv is missing: the iPhone will use its own voice. Get it from https://docs.astral.sh/uv/" }

if (Has claude) {
  Ok "Claude Code"
} else {
  Write-Host "  Installing Claude Code..."
  powershell -NoProfile -ExecutionPolicy Bypass -Command "irm https://claude.ai/install.ps1 | iex"
  RefreshPath
  if (Has claude) { Ok "Claude Code (run 'claude' once to sign in)" }
  else { Warn "Install Claude Code: https://docs.claude.com/en/docs/claude-code/setup and run 'claude' to sign in." }
}

# 2. Channel server ---------------------------------------------------------
Write-Host ""
Write-Host "2/4 Setting up the channel server..."
Push-Location channel; & $Bun install --no-summary; Pop-Location
$mcp = @{ mcpServers = @{ airclaude = @{ command = $Bun; args = @('run', (Join-Path $Root 'channel\server.ts')) } } }
[IO.File]::WriteAllText((Join-Path $Root '.mcp.json'), ($mcp | ConvertTo-Json -Depth 5))
Ok "Channel ready (.mcp.json)"

# 3. Kokoro voice (optional, ~340 MB) ---------------------------------------
Write-Host ""
Write-Host "3/4 Natural voice (Kokoro)..."
$models = Join-Path $Root 'tts\models'
if (-not (Test-Path (Join-Path $models 'kokoro-v1.0.onnx'))) {
  $ans = Read-Host "  Download the free Kokoro voice now? (~340 MB) [Y/n]"
  if ($ans -eq '' -or $ans -match '^[yYsS]') {
    New-Item -ItemType Directory -Force $models | Out-Null
    $base = 'https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.0'
    foreach ($f in @('kokoro-v1.0.onnx', 'voices-v1.0.bin')) {
      Write-Host "  Downloading $f..."
      curl.exe -L --fail -o (Join-Path $models $f) "$base/$f"
    }
  }
}
if (Test-Path (Join-Path $models 'kokoro-v1.0.onnx')) { Ok "Kokoro voice" } else { Warn "No Kokoro voice: the iPhone will use its own voice" }

# 4. Firewall: let the iPhone reach port 18790 ------------------------------
Write-Host ""
Write-Host "4/4 Windows Firewall..."
$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
  [Security.Principal.WindowsBuiltInRole]::Administrator)
if ($admin) {
  if (-not (Get-NetFirewallRule -DisplayName 'AirClaude' -ErrorAction SilentlyContinue)) {
    New-NetFirewallRule -DisplayName 'AirClaude' -Direction Inbound -Protocol TCP -LocalPort 18790 -Action Allow -Profile Private | Out-Null
  }
  Ok "Port 18790 open on private networks"
} else {
  Warn "When Windows Firewall asks about 'bun', tick Private networks and click Allow."
}

Write-Host ""
Write-Host "Done. Next steps:" -ForegroundColor Cyan
Write-Host "  1. Install the iPhone app with xtool (README -> Windows)"
Write-Host "  2. Double-click start.cmd (keep that window open: it is your Claude session)"
Write-Host "  3. In the app: Settings -> enter the Server, Port and Token shown by start.cmd -> Connect"
Write-Host ""
