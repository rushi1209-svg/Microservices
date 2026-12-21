# LOCAL ONLY. Bring the Minikube dev cluster back after a reboot / logon:
#   Docker Desktop -> minikube -> resource limits -> re-seed Moto -> minikube tunnel.
# Idempotent: safe to run while everything is already up. Log: ~/.minikube/start-local.log
# Registered at logon by the "Minikube local cluster" scheduled task.
$ErrorActionPreference = 'Continue'
$log = Join-Path $env:USERPROFILE '.minikube\start-local.log'
function Log($m) { "$(Get-Date -Format 's') $m" | Tee-Object -FilePath $log -Append }
$repo = Split-Path -Parent $PSScriptRoot

Log '--- start-local-cluster'

# 1. Docker
$dockerDesktop = Join-Path $env:LOCALAPPDATA 'Programs\DockerDesktop\Docker Desktop.exe'
if (-not (Get-Process 'Docker Desktop' -ErrorAction SilentlyContinue) -and (Test-Path $dockerDesktop)) {
  Log 'starting Docker Desktop'; Start-Process $dockerDesktop
}
$ok = $false
for ($i = 0; $i -lt 60; $i++) { docker info *> $null; if ($LASTEXITCODE -eq 0) { $ok = $true; break }; Start-Sleep 5 }
if (-not $ok) { Log 'Docker did not come up within 5 min; giving up'; exit 1 }
Log 'docker is up'

# 2. Minikube (keeps the saved 6 CPU / 8 GiB config)
$state = (minikube status --format '{{.Host}}' 2>$null)
if ($state -ne 'Running') { Log 'minikube start'; minikube start --memory=8192 --cpus=6 2>&1 | ForEach-Object { Log $_ } }
else { Log 'minikube already running' }

# 3. minikube does not resize an existing container, so re-apply the limits
docker update --cpus 6 --memory 8g --memory-swap 8g minikube 2>&1 | ForEach-Object { Log "docker update: $_" }

# 4. Wait for the API, then re-seed Moto (in-memory, empty after a restart)
$ready = $false
for ($i = 0; $i -lt 60; $i++) { kubectl -n aws-mock rollout status deploy/moto --timeout=10s *> $null; if ($LASTEXITCODE -eq 0) { $ready = $true; break }; Start-Sleep 5 }
if ($ready) {
  $bash = 'C:\Program Files\Git\bin\bash.exe'
  $env:MSYS_NO_PATHCONV = '1'
  Push-Location $repo
  & $bash scripts/aws-mock-seed.sh 2>&1 | ForEach-Object { Log "seed: $_" }
  Pop-Location
} else { Log 'moto not ready; skipped seeding' }

# 5. Tunnel (detached) unless one is already running
$tunnel = Get-CimInstance Win32_Process -Filter "Name='minikube.exe'" | Where-Object { $_.CommandLine -match 'tunnel' }
if ($tunnel) { Log "tunnel already running (PID $($tunnel.ProcessId))" }
else {
  $mk = (Get-Command minikube).Source
  $p = Start-Process -FilePath $mk -ArgumentList 'tunnel' -WindowStyle Hidden -PassThru `
        -RedirectStandardOutput (Join-Path $env:USERPROFILE '.minikube\tunnel.log') `
        -RedirectStandardError  (Join-Path $env:USERPROFILE '.minikube\tunnel.log.err')
  Log "started tunnel PID $($p.Id)"
}
Log 'done'
