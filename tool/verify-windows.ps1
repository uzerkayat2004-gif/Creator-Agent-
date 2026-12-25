# Owner Windows acceptance pass. Writes a pass/fail report with artifact paths.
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

$install = Join-Path $env:LOCALAPPDATA 'Programs\Creator Agent'
$launcher = Join-Path $install 'Creator Agent.exe'
$current = Join-Path $install 'current.txt'
Add-Result 'install-launcher' (Test-Path -LiteralPath $launcher) "Stable launcher $launcher" $launcher
$version = if (Test-Path -LiteralPath $current) { (Get-Content -LiteralPath $current -Raw).Trim() } else { '' }
$payload = Join-Path $install "app-$version"
Add-Result 'install-payload' (Test-Path -LiteralPath (Join-Path $payload 'Creator Agent.exe')) "Hidden payload $payload" $payload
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

$engines = Join-Path $payload 'data\engines'
$ffmpeg = Join-Path $engines 'ffmpeg.exe'
$ffprobe = Join-Path $engines 'ffprobe.exe'
Add-Result 'engine-ffmpeg' (Test-Path -LiteralPath $ffmpeg) $ffmpeg $ffmpeg
Add-Result 'engine-ffprobe' (Test-Path -LiteralPath $ffprobe) $ffprobe $ffprobe
Add-Result 'engine-node' (Test-Path -LiteralPath (Join-Path $payload 'data\runtime\node.exe')) 'Bundled Node'
Add-Result 'engine-python' (Test-Path -LiteralPath (Join-Path $payload 'data\python\python.exe')) 'Bundled Python'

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
