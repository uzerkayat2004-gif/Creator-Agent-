# Owner Windows acceptance pass. Writes a pass/fail report with artifact paths.
# Inspects the already installed app. Does not git pull or change this checkout.
param(
    [string]$ReportDir = ''
)
$ErrorActionPreference = 'Continue'
Set-Location (Join-Path $PSScriptRoot '..')
if (-not $ReportDir) {
    $ReportDir = Join-Path $PWD ("build\verify-windows-" + (Get-Date -Format 'yyyyMMdd-HHmmss'))
}
New-Item -ItemType Directory -Force -Path $ReportDir | Out-Null
$results = @()

function Add-Result($Name, $Ok, $Detail, $Artifact = '') {
    $script:results += [pscustomobject]@{
        name = $Name
        ok = [bool]$Ok
        detail = "$Detail"
        artifact = "$Artifact"
    }
    $mark = if ($Ok) { 'PASS' } else { 'FAIL' }
    Write-Host "$mark  $Name  $Detail"
}

function Read-InstalledVersion([string]$Install, [string]$CurrentFile) {
    $version = ''
    if (Test-Path -LiteralPath $CurrentFile) {
        $version = ((Get-Content -LiteralPath $CurrentFile -Raw) -replace '^\uFEFF', '').Trim()
    }
    if ($version -match '^\d+\.\d+\.\d+$') { return $version }
    if (Test-Path -LiteralPath $Install) {
        $payloads = @(Get-ChildItem -LiteralPath $Install -Directory -Force -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -match '^app-\d+\.\d+\.\d+$' } |
            Sort-Object Name -Descending)
        if ($payloads.Count -gt 0) { return $payloads[0].Name.Substring(4) }
    }
    return ''
}

$install = Join-Path $env:LOCALAPPDATA 'Programs\Creator Agent'
$launcher = Join-Path $install 'Creator Agent.exe'
$current = Join-Path $install 'current.txt'
Add-Result 'install-launcher' (Test-Path -LiteralPath $launcher) "Stable launcher $launcher" $launcher
$version = Read-InstalledVersion $install $current
$payload = if ($version) { Join-Path $install "app-$version" } else { '' }
$payloadExe = if ($payload) { Join-Path $payload 'Creator Agent.exe' } else { '' }
Add-Result 'install-payload' ($payloadExe -and (Test-Path -LiteralPath $payloadExe)) "Hidden payload $payload (current.txt -> app-$version)" $payload
$oldVersions = @()
if (Test-Path -LiteralPath $install) {
    $oldVersions = Get-ChildItem -LiteralPath $install -Directory | Where-Object { $_.Name -match '^\d+\.\d+\.\d+$' }
}
Add-Result 'install-migrated' ($oldVersions.Count -eq 0) ("Old version folders: " + (($oldVersions | ForEach-Object Name) -join ', '))
$desktop = Join-Path ([Environment]::GetFolderPath('Desktop')) 'Creator Agent.lnk'
$start = Join-Path ([Environment]::GetFolderPath('Programs')) 'Creator Agent.lnk'
Add-Result 'shortcut-desktop' (Test-Path -LiteralPath $desktop) $desktop $desktop
Add-Result 'shortcut-start' (Test-Path -LiteralPath $start) $start $start
$uninstall = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\CreatorAgent' -ErrorAction SilentlyContinue
Add-Result 'apps-features' ($uninstall -and $uninstall.Publisher -eq 'Uzer Kayat' -and $uninstall.DisplayIcon) ("Publisher=$($uninstall.Publisher) Version=$($uninstall.DisplayVersion) Icon=$($uninstall.DisplayIcon) Size=$($uninstall.EstimatedSize)")
$docs = Join-Path $install 'docs\QUICKSTART.md'
Add-Result 'docs-folder' (Test-Path -LiteralPath $docs) $docs $docs
$looseDocs = @('QUICKSTART.md', 'README.md', 'CREATOR-WORKFLOW-AUDIT.md', 'THIRD_PARTY_NOTICES.md') | Where-Object { Test-Path -LiteralPath (Join-Path $install $_) }
Add-Result 'docs-not-beside-exe' ($looseDocs.Count -eq 0) ("Loose docs: " + ($looseDocs -join ', '))

function Read-RuntimeRoot([string]$Install, [string]$Payload) {
    $runtimeFile = Join-Path $Install 'runtime.txt'
    $hash = ''
    if (Test-Path -LiteralPath $runtimeFile) {
        $hash = ((Get-Content -LiteralPath $runtimeFile -Raw) -replace '^\uFEFF', '').Trim()
    }
    if (-not $hash -and $Payload) {
        $ref = Join-Path $Payload 'data\runtime-ref.json'
        if (Test-Path -LiteralPath $ref) {
            try { $hash = (Get-Content -LiteralPath $ref -Raw | ConvertFrom-Json).hash } catch { }
        }
    }
    if ($hash) {
        $short = if ($hash.Length -gt 12) { $hash.Substring(0, 12) } else { $hash }
        $shared = Join-Path $Install "runtime-$short"
        if (Test-Path -LiteralPath (Join-Path $shared 'runtime\node.exe')) { return $shared }
    }
    if ($Payload -and (Test-Path -LiteralPath (Join-Path $Payload 'data\runtime\node.exe'))) {
        return (Join-Path $Payload 'data')
    }
    return ''
}

$runtimeRoot = Read-RuntimeRoot $install $payload
$engines = if ($runtimeRoot) { Join-Path $runtimeRoot 'engines' } else { '' }
$ffmpeg = if ($engines) { Join-Path $engines 'ffmpeg.exe' } else { '' }
$ffprobe = if ($engines) { Join-Path $engines 'ffprobe.exe' } else { '' }
Add-Result 'engine-ffmpeg' ($ffmpeg -and (Test-Path -LiteralPath $ffmpeg)) $(if ($ffmpeg) { $ffmpeg } else { 'runtime folder was not found' }) $ffmpeg
Add-Result 'engine-ffprobe' ($ffprobe -and (Test-Path -LiteralPath $ffprobe)) $(if ($ffprobe) { $ffprobe } else { 'runtime folder was not found' }) $ffprobe
Add-Result 'engine-node' ($runtimeRoot -and (Test-Path -LiteralPath (Join-Path $runtimeRoot 'runtime\node.exe'))) $(if ($runtimeRoot) { "Bundled Node under $runtimeRoot" } else { 'runtime folder was not found' })
Add-Result 'engine-python' ($runtimeRoot -and (Test-Path -LiteralPath (Join-Path $runtimeRoot 'python\python.exe'))) $(if ($runtimeRoot) { "Bundled Python under $runtimeRoot" } else { 'runtime folder was not found' })
Add-Result 'runtime-shared' ($runtimeRoot -and ($runtimeRoot -notlike '*\app-*')) $(if ($runtimeRoot) { $runtimeRoot } else { 'shared runtime-<hash> folder missing' }) $runtimeRoot

$nodeExe = if ($runtimeRoot) { Join-Path $runtimeRoot 'runtime\node.exe' } else { '' }
$openclawMjs = if ($runtimeRoot) { Join-Path $runtimeRoot 'openclaw\openclaw.mjs' } else { '' }
$distJs = if ($runtimeRoot) { Join-Path $runtimeRoot 'openclaw\node_modules\openclaw\dist\entry.js' } else { '' }
$distMjs = if ($runtimeRoot) { Join-Path $runtimeRoot 'openclaw\node_modules\openclaw\dist\entry.mjs' } else { '' }
$distOk = ($distJs -and (Test-Path -LiteralPath $distJs)) -or ($distMjs -and (Test-Path -LiteralPath $distMjs))
Add-Result 'engine-openclaw-dist' $distOk $(if ($distOk) { 'node_modules\openclaw\dist\entry.(m)js' } else { 'OpenClaw dist/entry.(m)js is missing' })
$versionOk = $false
$versionDetail = 'OpenClaw --version did not run'
if ($nodeExe -and $openclawMjs -and (Test-Path -LiteralPath $nodeExe) -and (Test-Path -LiteralPath $openclawMjs)) {
    Push-Location $runtimeRoot
    try {
        $versionOut = & $nodeExe $openclawMjs --version 2>&1 | Out-String
        $versionOk = ($LASTEXITCODE -eq 0 -and $versionOut -match 'OpenClaw')
        $versionDetail = $versionOut.Trim()
    } finally {
        Pop-Location
    }
}
Add-Result 'engine-openclaw-version' $versionOk $versionDetail

$healthReport = Join-Path $ReportDir 'engine-health.txt'
$healthOk = $false
$healthDetail = 'Local engine health check did not run'
if ($versionOk -and $payload) {
    $healthPort = 19489
    $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
    $listener.Start()
    $healthPort = ([System.Net.IPEndPoint]$listener.LocalEndpoint).Port
    $listener.Stop()
    $engineHome = Join-Path $ReportDir 'engine-home'
    New-Item -ItemType Directory -Force -Path $engineHome, (Join-Path $engineHome 'state'), (Join-Path $engineHome 'workspace') | Out-Null
    $token = [guid]::NewGuid().ToString('N')
    $env:OPENCLAW_HOME = $engineHome
    $env:OPENCLAW_STATE_DIR = Join-Path $engineHome 'state'
    $env:OPENCLAW_CONFIG_PATH = Join-Path $engineHome 'openclaw.json'
    $env:OPENCLAW_PROFILE = 'creator-agent-verify'
    $env:OPENCLAW_GATEWAY_TOKEN = $token
    $env:OPENCLAW_SUPPRESS_UPDATE_CHECK = '1'
    $cfg = @{
        gateway = @{
            mode = 'local'
            port = $healthPort
            bind = 'loopback'
            auth = @{ mode = 'token' }
        }
    } | ConvertTo-Json -Depth 5
    Set-Content -LiteralPath $env:OPENCLAW_CONFIG_PATH -Value $cfg -Encoding utf8
    $mjsArg = '"' + $openclawMjs.Replace('"', '\"') + '"'
    $proc = Start-Process -FilePath $nodeExe -ArgumentList @($mjsArg, 'gateway', 'run', '--port', "$healthPort", '--bind', 'loopback', '--auth', 'token', '--compact') -WorkingDirectory (Join-Path $engineHome 'workspace') -PassThru -WindowStyle Hidden -RedirectStandardOutput (Join-Path $ReportDir 'engine-stdout.txt') -RedirectStandardError (Join-Path $ReportDir 'engine-stderr.txt')
    try {
        $deadline = (Get-Date).AddSeconds(90)
        while ((Get-Date) -lt $deadline -and -not $healthOk) {
            if ($proc.HasExited) { break }
            foreach ($path in '/health', '/healthz') {
                try {
                    $response = Invoke-WebRequest -Uri "http://127.0.0.1:$healthPort$path" -Headers @{ Authorization = "Bearer $token" } -UseBasicParsing -TimeoutSec 3
                    $healthDetail = "HTTP $($response.StatusCode) $path $($response.Content)"
                    if ($response.StatusCode -ge 200 -and $response.StatusCode -lt 300) {
                        $healthOk = $true
                        break
                    }
                } catch {
                    $healthDetail = $_.Exception.Message
                }
            }
            if (-not $healthOk) { Start-Sleep -Milliseconds 500 }
        }
        if ($proc.HasExited) {
            $healthDetail = "Gateway exited $($proc.ExitCode). $healthDetail"
        }
    } finally {
        if (-not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }
    }
    @(
        "port=$healthPort"
        "ok=$healthOk"
        $healthDetail
    ) | Set-Content -LiteralPath $healthReport -Encoding utf8
}
Add-Result 'engine-gateway-health' $healthOk $healthDetail $healthReport

$mediaReport = Join-Path $ReportDir 'short-render.txt'
flutter test test\short_render_test.dart --reporter expanded *> $mediaReport
Add-Result 'roman-roads-short' ($LASTEXITCODE -eq 0) "See $mediaReport" $mediaReport

$browserReport = Join-Path $ReportDir 'browser-isolation.txt'
flutter test test\v0130_browser_test.dart --reporter expanded *> $browserReport
Add-Result 'R52-browser-isolation' ($LASTEXITCODE -eq 0) "Project A/B isolation tests. Live takeover still needs the running viewer." $browserReport

$widgetReport = Join-Path $ReportDir 'widget-acceptance.txt'
flutter test test\v0140_round2_widget_test.dart test\v0140_round2_test.dart --reporter expanded *> $widgetReport
Add-Result 'project-open-surfaces' ($LASTEXITCODE -eq 0) "R31/R55/R58/R62 widget and unit coverage" $widgetReport

$unitReport = Join-Path $ReportDir 'flutter-test.txt'
flutter test --reporter expanded *> $unitReport
Add-Result 'flutter-test' ($LASTEXITCODE -eq 0) "Full Flutter suite" $unitReport

$report = Join-Path $ReportDir 'report.json'
$summary = [pscustomobject]@{
    generatedAt = (Get-Date).ToString('o')
    passed = @($results | Where-Object ok).Count
    failed = @($results | Where-Object { -not $_.ok }).Count
    results = $results
}
$summary | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $report -Encoding utf8
Write-Host "Report: $report"
if ($summary.failed -gt 0) { exit 1 }
