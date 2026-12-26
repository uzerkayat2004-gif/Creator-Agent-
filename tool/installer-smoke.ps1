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
    $legacy = Join-Path $Payload 'data\runtime\node.exe'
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
    'data\openclaw-plugin\openclaw.plugin.json',
    'data\openclaw-plugin\creator_toolkit.py',
    'data\runtime-ref.json'
)
$runtimeRequired = @(
    'runtime\node.exe',
    'openclaw\openclaw.mjs',
    'openclaw\node_modules\openclaw\openclaw.mjs',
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
$distJs = Join-Path $Runtime 'openclaw\node_modules\openclaw\dist\entry.js'
$distMjs = Join-Path $Runtime 'openclaw\node_modules\openclaw\dist\entry.mjs'
if (-not (Test-Path -LiteralPath $distJs) -and -not (Test-Path -LiteralPath $distMjs)) {
    throw 'Installer payload is missing openclaw\node_modules\openclaw\dist\entry.(m)js'
}
$yamlDirectives = Join-Path $Runtime 'openclaw\node_modules\openclaw\node_modules\yaml\dist\doc\directives.js'
if (-not (Test-Path -LiteralPath $yamlDirectives)) {
    $found = @(Get-ChildItem -LiteralPath (Join-Path $Runtime 'openclaw') -Recurse -Filter 'directives.js' -File -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -match '[\\/]yaml[\\/]dist[\\/]doc[\\/]directives\.js$' })
    if ($found.Count -eq 0) {
        throw 'Installer payload is missing yaml\dist\doc\directives.js'
    }
}
$node = Join-Path $Runtime 'runtime\node.exe'
$mjs = Join-Path $Runtime 'openclaw\openclaw.mjs'
Push-Location $Runtime
try {
    $versionOut = & $node $mjs --version 2>&1 | Out-String
    if ($LASTEXITCODE -ne 0 -or $versionOut -notmatch 'OpenClaw') {
        throw "Payload OpenClaw failed --version: $versionOut"
    }
} finally {
    Pop-Location
}
Write-Output "Installer smoke passed for $Payload + $Runtime"
