# Isolate generated Flutter tooling from concurrent development and debug tests.
# Uses the existing Flutter/Android SDK and local review signing key.
$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$review = Join-Path $repo 'build\phase5-android'
$stage = Join-Path $review ('stage-' + [Guid]::NewGuid().ToString('N'))
$prev = $env:CREATOR_AGENT_PHASE5_BUILD
New-Item -ItemType Directory -Path "$stage\android\app" -Force | Out-Null
foreach ($item in 'pubspec.yaml','pubspec.lock','assets','lib','android\gradle','android\build.gradle.kts','android\settings.gradle.kts','android\gradle.properties','android\gradlew','android\gradlew.bat','android\app\build.gradle.kts','android\app\src') {
    Copy-Item -LiteralPath (Join-Path $repo $item) -Destination (Join-Path $stage $item) -Recurse
}
Push-Location $stage
try {
    $env:CREATOR_AGENT_PHASE5_BUILD = '1'
    # The USB rehearsal uses adb reverse. Permit HTTP only to loopback and
    # only inside the review package. Leave the app's main manifest alone.
    $main = Join-Path $stage 'android\app\src\main'
    New-Item -ItemType Directory -Path "$main\res\xml" -Force | Out-Null
    [IO.File]::WriteAllText("$main\res\xml\review_network.xml", @'
<network-security-config>
  <base-config cleartextTrafficPermitted="false"/>
  <domain-config cleartextTrafficPermitted="true">
    <domain includeSubdomains="false">127.0.0.1</domain>
    <domain includeSubdomains="false">localhost</domain>
  </domain-config>
</network-security-config>
'@)
    $manifestPath = Join-Path $main 'AndroidManifest.xml'
    $text = [IO.File]::ReadAllText($manifestPath)
    $text = $text.Replace('<application','<application android:networkSecurityConfig="@xml/review_network"')
    $text = $text.Replace('</application>', '<meta-data android:name="io.flutter.network-policy" android:resource="@xml/review_network"/></application>')
    [IO.File]::WriteAllText($manifestPath, $text)
    # A --no-pub build can pick up a debug registrant with integration_test.
    # Let Flutter regenerate its release plugin list in the isolated tree.
    & flutter.bat build apk --release --target-platform android-arm64
    if ($LASTEXITCODE) { throw 'Android release build failed.' }
    if ((Get-FileHash 'pubspec.lock').Hash -ne (Get-FileHash "$repo\pubspec.lock").Hash) {
        throw 'Unexpected dependency changes in the isolated build.'
    }
    $apk = Join-Path $stage 'build\app\outputs\flutter-apk\app-release.apk'
    $tools = Get-ChildItem "$env:ANDROID_HOME\build-tools" -Directory |
        Where-Object { Test-Path "$($_.FullName)\apksigner.bat" } |
        Sort-Object Name -Descending | Select-Object -First 1
    & "$($tools.FullName)\apksigner.bat" verify $apk
    if ($LASTEXITCODE) { throw 'Unexpected APK signature.' }
    $manifest = & "$($tools.FullName)\aapt.exe" dump badging $apk
    if ($LASTEXITCODE -or !($manifest -match "^package: name='studio\.creator\.creator_agent\.review5'")) {
        throw 'Review APK has the wrong package name.'
    }
    $dest = Join-Path $review 'Creator-Agent-Phase5-arm64.apk'
    Copy-Item -LiteralPath $apk -Destination $dest -Force
    Get-FileHash -LiteralPath $dest
} finally {
    $env:CREATOR_AGENT_PHASE5_BUILD = $prev
    Pop-Location
    $created = Get-Item -LiteralPath $stage
    if ($created.Parent.FullName -eq (Resolve-Path -LiteralPath $review).Path -and
        $created.Name -match '^stage-[0-9a-f]{32}$' -and
        !($created.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        Remove-Item -LiteralPath $created.FullName -Recurse -Force
    }
}
