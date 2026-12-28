# Verify a staged Windows payload contains the app and bundled runtime components.
param(
    [string]$Payload = '',
    [string]$Runtime = ''
)
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')
if (-not $Payload) {
    $Payload = Join-Path $PWD 'build\stage-smoke'
}
if (-not $Runtime) {
    $legacy = Join-Path $Payload 'data\python\python.exe'
    if (Test-Path -LiteralPath $legacy) {
        $Runtime = Join-Path $Payload 'data'
    } else {
        $Runtime = $Payload
    }
}
$appRequired = @(
    'Creator Agent.exe',
    'Launcher.exe',
    'Uninstall.exe',
    'Update.exe',
    'docs\QUICKSTART.md',
    'data\toolkit\browser_service.py',
    'data\toolkit\creator_toolkit.py',
    'data\toolkit\footage_analyzer.py',
    'data\runtime-ref.json'
)
$runtimeRequired = @(
    'python\python.exe',
    'engines\ffmpeg.exe',
    'engines\ffprobe.exe',
    'MANIFEST.json'
)
$missing = @()
foreach ($rel in $appRequired) {
    $path = Join-Path $Payload $rel
    if (-not (Test-Path -LiteralPath $path)) { $missing += "app:$rel" }
}
foreach ($rel in $runtimeRequired) {
    $path = Join-Path $Runtime $rel
    if (-not (Test-Path -LiteralPath $path)) { $missing += "runtime:$rel" }
}
if ($missing.Count) {
    throw ("Installer payload is missing:`n - " + ($missing -join "`n - "))
}
Write-Output "Installer smoke passed for $Payload + $Runtime"
