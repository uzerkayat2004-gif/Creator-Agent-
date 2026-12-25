# Verify a staged Windows payload contains the bundled runtime.
param(
    [string]$Payload = ''
)
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')
if (-not $Payload) {
    $Payload = Join-Path $PWD 'build\stage-smoke'
}
$required = @(
    'Creator Agent.exe',
    'Launcher.exe',
    'Uninstall.exe',
    'docs\QUICKSTART.md',
    'data\runtime\node.exe',
    'data\openclaw\openclaw.mjs',
    'data\openclaw-plugin\openclaw.plugin.json',
    'data\openclaw-plugin\creator_toolkit.py',
    'data\python\python.exe',
    'data\engines\ffmpeg.exe',
    'data\engines\ffprobe.exe'
)
$missing = @()
foreach ($rel in $required) {
    $path = Join-Path $Payload $rel
    if (-not (Test-Path -LiteralPath $path)) { $missing += $rel }
}
if ($missing.Count) {
    throw ("Installer payload is missing:`n - " + ($missing -join "`n - "))
}
Write-Output "Installer smoke passed for $Payload"
