$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')
$version = '0.14.1'
$pubspec = Get-Content -LiteralPath 'pubspec.yaml' | Where-Object { $_ -match '^version:\s*([0-9]+\.[0-9]+\.[0-9]+)' } | Select-Object -First 1
if ($pubspec -match '^version:\s*([0-9]+\.[0-9]+\.[0-9]+)') { $version = $Matches[1] }
$out = Join-Path (Resolve-Path '..\output') "release-$version"
$stage = Join-Path $PWD ("build\stage-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path "$stage\data", "$stage\docs", $out -Force | Out-Null
foreach ($file in 'Creator Agent.exe', 'flutter_windows.dll', 'license.windows_flutter.md', 'THIRD_PARTY_NOTICES.md', 'data\app.so', 'data\DeviceLogin.exe', 'data\icudtl.dat') {
    Copy-Item -LiteralPath "build\desktop\$file" -Destination "$stage\$file"
}
Copy-Item -LiteralPath 'build\desktop\data\flutter_assets' -Destination "$stage\data" -Recurse
Copy-Item -LiteralPath 'build\desktop\data\openclaw-plugin' -Destination "$stage\data" -Recurse
foreach ($name in 'runtime', 'openclaw', 'python', 'engines', 'ms-playwright', 'piper') {
    $src = Join-Path 'build\desktop\data' $name
    if (Test-Path -LiteralPath $src) {
        Copy-Item -LiteralPath $src -Destination "$stage\data" -Recurse
    }
}
if (-not (Test-Path -LiteralPath "$stage\data\runtime\node.exe") -or -not (Test-Path -LiteralPath "$stage\data\openclaw\openclaw.mjs")) {
    throw 'Bundled Node and OpenClaw are missing. Run tool\fetch-bundled-runtime.ps1 and tool\build-desktop.ps1 first.'
}

function Get-LongFsPath([string]$Path) {
    $full = [System.IO.Path]::GetFullPath($Path)
    if ($full.StartsWith('\\?\')) { return $full }
    if ($full.StartsWith('\\')) { return '\\?\UNC\' + $full.Substring(2) }
    return '\\?\' + $full
}

function Remove-StagedDevFiles([string]$Root) {
    $openclaw = Join-Path $Root 'data\openclaw'
    if (-not (Test-Path -LiteralPath $openclaw)) { return }
    $longRoot = Get-LongFsPath $openclaw
    foreach ($file in [System.IO.Directory]::EnumerateFiles($longRoot, '*', [System.IO.SearchOption]::AllDirectories)) {
        if ($file -notmatch '[\\/]node_modules[\\/]') { continue }
        $name = [System.IO.Path]::GetFileName($file).ToLowerInvariant()
        $drop = $name.EndsWith('.map') -or $name.EndsWith('.d.ts') -or $name.EndsWith('.d.mts') -or $name.EndsWith('.d.cts') -or $name.EndsWith('.tsbuildinfo')
        if (-not $drop -and ($name.EndsWith('.ts') -or $name.EndsWith('.tsx') -or $name.EndsWith('.mts') -or $name.EndsWith('.cts'))) {
            $stem = $file.Substring(0, $file.Length - [System.IO.Path]::GetExtension($file).Length)
            foreach ($ext in '.js', '.mjs', '.cjs') {
                if ([System.IO.File]::Exists($stem + $ext)) { $drop = $true; break }
            }
        }
        if ($drop) { try { [System.IO.File]::Delete($file) } catch { } }
    }
    $devDirs = @('test', 'tests', '__tests__', 'docs', 'doc', 'example', 'examples', '.github')
    $dirs = @([System.IO.Directory]::EnumerateDirectories($longRoot, '*', [System.IO.SearchOption]::AllDirectories))
    foreach ($dir in ($dirs | Sort-Object { $_.Length } -Descending)) {
        if ($dir -notmatch '[\\/]node_modules[\\/]') { continue }
        $leaf = [System.IO.Path]::GetFileName($dir.TrimEnd('\')).ToLowerInvariant()
        if ($devDirs -notcontains $leaf) { continue }
        $parent = [System.IO.Path]::GetFileName([System.IO.Path]::GetDirectoryName($dir.TrimEnd('\')))
        if ($parent -eq 'node_modules' -or $parent.StartsWith('@')) { continue }
        try { [System.IO.Directory]::Delete($dir, $true) } catch { }
    }
}

Remove-StagedDevFiles $stage

$stageOpenclaw = Join-Path $stage 'data\openclaw'
$stageNode = Join-Path $stage 'data\runtime\node.exe'
$stageMjs = Join-Path $stageOpenclaw 'openclaw.mjs'
$stageDistJs = Join-Path $stageOpenclaw 'node_modules\openclaw\dist\entry.js'
$stageDistMjs = Join-Path $stageOpenclaw 'node_modules\openclaw\dist\entry.mjs'
if (-not (Test-Path -LiteralPath $stageDistJs) -and -not (Test-Path -LiteralPath $stageDistMjs)) {
    throw 'Staged OpenClaw is missing node_modules\openclaw\dist\entry.(m)js'
}
Push-Location $stage
try {
    $versionOut = & $stageNode $stageMjs --version 2>&1 | Out-String
    if ($LASTEXITCODE -ne 0 -or $versionOut -notmatch 'OpenClaw') {
        throw "Staged OpenClaw failed --version from the stage folder: $versionOut"
    }
} finally {
    Pop-Location
}

foreach ($doc in 'QUICKSTART.md', 'README.md', 'CREATOR-WORKFLOW-AUDIT.md', 'THIRD_PARTY_NOTICES.md') {
    if (Test-Path -LiteralPath $doc) { Copy-Item $doc "$stage\docs" -Force }
}
if (Test-Path -LiteralPath 'docs') {
    Copy-Item 'docs\*' "$stage\docs" -Force
}

# Conservative install prefix: 20-character user name, Local AppData, stable folder, app-<ver>.
$installPrefix = "C:\Users\WWWWWWWWWWWWWWWWWWWW\AppData\Local\Programs\Creator Agent\app-$version"
$maxPath = 240
$tooLong = @()
$stageFull = [System.IO.Path]::GetFullPath($stage)
$stageLong = Get-LongFsPath $stageFull
foreach ($entry in [System.IO.Directory]::EnumerateFileSystemEntries($stageLong, '*', [System.IO.SearchOption]::AllDirectories)) {
    $plain = $entry
    if ($plain.StartsWith('\\?\')) { $plain = $plain.Substring(4) }
    $rel = $plain.Substring($stageFull.Length).TrimStart('\')
    $full = Join-Path $installPrefix $rel
    if ($full.Length -gt $maxPath) { $tooLong += "$($full.Length) $full" }
}
if ($tooLong.Count) {
    throw ("Payload paths exceed $maxPath characters under the install directory:`n" + ($tooLong -join "`n"))
}

$index = Join-Path $PWD 'build\files.txt'
Get-ChildItem $stage -Recurse -File | ForEach-Object { $_.FullName.Substring($stage.Length + 1) } | Set-Content -Encoding utf8 -LiteralPath $index
$cs = "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
$res = & "$PSScriptRoot\compile-windows-res.ps1"
$flags = @('/nologo', '/target:winexe', '/optimize+', '/platform:x64', '/win32icon:windows\runner\resources\app_icon.ico', '/r:System.IO.Compression.dll', '/r:Microsoft.CSharp.dll', '/r:System.Windows.Forms.dll')
if ($res) { $flags = @('/win32res:' + $res) + $flags }
$launcherArgs = @('/nologo', '/target:winexe', '/optimize+', '/platform:x64', '/win32icon:windows\runner\resources\app_icon.ico', '/r:System.Windows.Forms.dll', "/out:$stage\Launcher.exe", 'tool\StableLauncher.cs')
if ($res) { $launcherArgs = @('/win32res:' + $res) + $launcherArgs }
& $cs @launcherArgs
if ($LASTEXITCODE) { throw 'Stable launcher compilation failed' }
Copy-Item -LiteralPath 'tool\windows-long-paths.config' -Destination "$stage\Uninstall.exe.config" -Force
& $cs @flags /define:UNINSTALL "/resource:$index,files" "/out:$stage\Uninstall.exe" tool\WindowsSetup.cs
if ($LASTEXITCODE) { throw 'Uninstaller compilation failed' }
Add-Type -AssemblyName System.IO.Compression.FileSystem
$zip = "$stage.zip"
[System.IO.Compression.ZipFile]::CreateFromDirectory($stage, $zip)
$setup = Join-Path $out 'Creator-Agent-Setup.exe'
& $cs @flags "/resource:$zip,payload" "/out:$setup" tool\WindowsSetup.cs
if ($LASTEXITCODE) { throw 'Installer compilation failed' }
Copy-Item -LiteralPath 'tool\windows-long-paths.config' -Destination "$setup.config" -Force
# Optional Authenticode hook. Set CREATOR_AGENT_SIGN_CERT to a PFX path. Nothing is purchased here.
if ($env:CREATOR_AGENT_SIGN_CERT) {
    $signtool = Get-Command signtool.exe -ErrorAction SilentlyContinue
    if (-not $signtool) { throw 'CREATOR_AGENT_SIGN_CERT is set but signtool.exe is missing.' }
    & $signtool.Source sign /fd SHA256 /f $env:CREATOR_AGENT_SIGN_CERT /p $env:CREATOR_AGENT_SIGN_PASSWORD /tr http://timestamp.digicert.com /td SHA256 $setup
    if ($LASTEXITCODE) { throw 'Code signing failed' }
} else {
    Write-Warning 'Code signing is not set up. SmartScreen will warn until a certificate is added via CREATOR_AGENT_SIGN_CERT.'
}
$src = Join-Path $out 'Creator-Agent-Source.zip'
tar.exe -a -cf $src --exclude 'GeneratedPluginRegistrant.java' lib assets openclaw-plugin gateway tool test docs _specs .metadata .gitignore README.md CREATOR-WORKFLOW-AUDIT.md QUICKSTART.md THIRD_PARTY_NOTICES.md pubspec.yaml pubspec.lock analysis_options.yaml android/app/src android/app/build.gradle.kts android/build.gradle.kts android/gradle android/gradlew android/gradlew.bat android/settings.gradle.kts android/gradle.properties android/.gitignore windows/runner windows/.gitignore windows/CMakeLists.txt windows/flutter/CMakeLists.txt windows/flutter/generated_plugin_registrant.cc windows/flutter/generated_plugin_registrant.h windows/flutter/generated_plugins.cmake
if ($LASTEXITCODE) { throw 'Source archive failed' }
Get-FileHash -LiteralPath $setup, $src -Algorithm SHA256 | ForEach-Object { $_.Hash.ToLower() + '  ' + (Split-Path $_.Path -Leaf) } | Set-Content "$out\SHA256SUMS"
Copy-Item "$out\SHA256SUMS" "$out\SHA256SUMS.txt" -Force
Write-Output $setup
