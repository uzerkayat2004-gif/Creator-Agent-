# Install the debug/release APK on a connected phone and run integration checks.
param(
    [string]$Apk = '',
    [string]$ReportDir = ''
)
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')
$fetch = Get-Content -LiteralPath 'tool\fetch-bundled-runtime.ps1' -Raw
if ($fetch -notmatch "import '\./node_modules/openclaw/openclaw\.mjs'") {
    throw 'tool\fetch-bundled-runtime.ps1 must write the openclaw.mjs shim so dist resolves beside the package.'
}
if (-not $ReportDir) {
    $ReportDir = Join-Path $PWD ("build\verify-android-" + (Get-Date -Format 'yyyyMMdd-HHmmss'))
}
New-Item -ItemType Directory -Force -Path $ReportDir | Out-Null
$adb = Get-Command adb -ErrorAction SilentlyContinue
if (-not $adb) { throw 'adb is not on PATH. Install Android platform-tools.' }
$devices = & adb devices | Select-String "`tdevice$"
if (-not $devices) { throw 'No Android phone is connected with USB debugging enabled.' }
if (-not $Apk) {
    flutter build apk --release
    $Apk = Join-Path $PWD 'build\app\outputs\flutter-apk\app-release.apk'
}
if (-not (Test-Path -LiteralPath $Apk)) { throw "APK not found: $Apk" }
& adb install -r $Apk
$manifest = Join-Path $ReportDir 'apk-manifest.txt'
& adb shell dumpsys package studio.creator.creator_agent > $manifest
$perm = Select-String -Path $manifest -Pattern 'android.permission.INTERNET'
$results = @(
    [pscustomobject]@{ name = 'apk-installed'; ok = $true; artifact = $Apk }
    [pscustomobject]@{ name = 'internet-permission'; ok = [bool]$perm; artifact = $manifest }
)
flutter test integration_test\short_render_test.dart -d android --reporter expanded *> (Join-Path $ReportDir 'integration.txt')
$results += [pscustomobject]@{ name = 'integration'; ok = ($LASTEXITCODE -eq 0); artifact = (Join-Path $ReportDir 'integration.txt') }
$report = Join-Path $ReportDir 'report.json'
@{ generatedAt = (Get-Date).ToString('o'); results = $results } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $report -Encoding utf8
Write-Output $report
if ($results | Where-Object { -not $_.ok }) { exit 1 }
