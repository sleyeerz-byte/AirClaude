# AirClaude - starts Claude Code with the AirClaude channel and keeps the PC awake.
# Run start.cmd (double-click) or: powershell -ExecutionPolicy Bypass -File windows\start.ps1
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root
if (-not (Test-Path .mcp.json)) { Write-Host "Run setup.cmd first"; exit 1 }
foreach ($p in @("$env:USERPROFILE\.bun\bin", "$env:USERPROFILE\.local\bin")) {
  if ((Test-Path $p) -and ($env:Path -notlike "*$p*")) { $env:Path += ";$p" }
}

$Port = if ($env:AIRCLAUDE_PORT) { $env:AIRCLAUDE_PORT } else { '18790' }
$State = Join-Path $env:USERPROFILE '.claude\channels\airclaude'
$TokenFile = Join-Path $State '.channel-token'

Write-Host ""
Write-Host "Values for the app (Settings):" -ForegroundColor Cyan
$server = $null
$ts = 'C:\Program Files\Tailscale\tailscale.exe'
if (Test-Path $ts) {
  try { $server = ((& $ts status --json | ConvertFrom-Json).Self.DNSName).TrimEnd('.') } catch {}
}
if ($server) {
  Write-Host "   Server:   $server   (Tailscale: works on Wi-Fi and mobile data)"
} else {
  $ip = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
    Where-Object { $_.IPAddress -notmatch '^(127\.|169\.254\.|100\.)' -and $_.PrefixOrigin -ne 'WellKnown' } |
    Sort-Object InterfaceMetric | Select-Object -First 1 -ExpandProperty IPAddress
  Write-Host "   Server:   $ip   (same Wi-Fi only; install Tailscale for mobile data)"
}
Write-Host "   Port:     $Port"
if (Test-Path $TokenFile) { Write-Host "   Token:    $(Get-Content $TokenFile)" }
else { Write-Host "   Token:    created on first start; see it at http://localhost:$Port" }
Write-Host ""

# Natural free voice (Kokoro) on this PC; without it the iPhone uses its own voice
if ((Test-Path tts\models\kokoro-v1.0.onnx) -and (Get-Command uv -ErrorAction SilentlyContinue)) {
  $up = $false
  try { Invoke-WebRequest -UseBasicParsing -TimeoutSec 1 http://127.0.0.1:18791/health | Out-Null; $up = $true } catch {}
  if (-not $up) {
    New-Item -ItemType Directory -Force $State | Out-Null
    Start-Process -WindowStyle Hidden -FilePath uv -ArgumentList 'run', '--quiet', 'tts\kokoro_server.py' `
      -RedirectStandardOutput (Join-Path $State 'tts.log') -RedirectStandardError (Join-Path $State 'tts.err.log')
    Write-Host "Kokoro voice starting (log: $State\tts.log)"
  } else { Write-Host "Kokoro voice already running" }
}

# Keep the PC awake while this window is open (released when it closes)
Add-Type -Namespace AirClaude -Name Power -MemberDefinition '[DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint f);'
[AirClaude.Power]::SetThreadExecutionState([uint32]'0x80000001') | Out-Null   # ES_CONTINUOUS | ES_SYSTEM_REQUIRED

# Claude model chosen from the app or the dashboard (haiku / sonnet / opus; default sonnet).
# Changing it there restarts Claude here with --continue, so the conversation carries on.
function Get-Model {
  try { $m = (Get-Content (Join-Path $State 'settings.json') -Raw | ConvertFrom-Json).model; if ($m) { return $m } } catch {}
  return 'sonnet'
}
# Lean mode (default): the voice session loads only what it uses (~22k tokens per call
# instead of ~60k with every plugin, skill and connector). $env:AIRCLAUDE_FULL=1 loads everything.
# $env:AIRCLAUDE_EFFORT = medium / high thinks more before answering; low is cheaper and faster.
$lean = @()
if (-not $env:AIRCLAUDE_FULL) {
  $env:ENABLE_CLAUDEAI_MCP_SERVERS = 'false'
  $effort = if ($env:AIRCLAUDE_EFFORT) { $env:AIRCLAUDE_EFFORT } else { 'low' }
  $lean = @('--setting-sources', 'project,local', '--strict-mcp-config', '--mcp-config', '.mcp.json',
            '--disable-slash-commands', '--chrome', '--effort', $effort,
            '--tools', 'Bash,Read,Edit,Write,Glob,Grep,WebSearch,WebFetch')
  Write-Host "Lean mode: only AirClaude + Claude in Chrome (set AIRCLAUDE_FULL=1 for everything)"
}
$continue = @()
$env:AIRCLAUDE_LOOP = '1'   # lets the server restart Claude here on a model change
while ($true) {
  $model = Get-Model
  Write-Host "Claude model: $model"
  & claude @continue --model $model @lean --dangerously-load-development-channels 'server:airclaude'
  $flag = Join-Path $State '.restart'
  if (Test-Path $flag) {
    Remove-Item $flag -Force
    $continue = @('--continue')
    Write-Host ""; Write-Host "Switching model, reopening Claude..."
    continue
  }
  break
}
