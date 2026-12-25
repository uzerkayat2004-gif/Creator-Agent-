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
    'data\openclaw\node_modules\openclaw\openclaw.mjs',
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
$distJs = Join-Path $Payload 'data\openclaw\node_modules\openclaw\dist\entry.js'
$distMjs = Join-Path $Payload 'data\openclaw\node_modules\openclaw\dist\entry.mjs'
if (-not (Test-Path -LiteralPath $distJs) -and -not (Test-Path -LiteralPath $distMjs)) {
    throw 'Installer payload is missing data\openclaw\node_modules\openclaw\dist\entry.(m)js'
}
$node = Join-Path $Payload 'data\runtime\node.exe'
$mjs = Join-Path $Payload 'data\openclaw\openclaw.mjs'
Push-Location $Payload
try {
    $versionOut = & $node $mjs --version 2>&1 | Out-String
    if ($LASTEXITCODE -ne 0 -or $versionOut -notmatch 'OpenClaw') {
        throw "Payload OpenClaw failed --version: $versionOut"
    }
} finally {
    Pop-Location
}
Write-Output "Installer smoke passed for $Payload"
