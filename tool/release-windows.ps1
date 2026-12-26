$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')
$version = '0.14.2'
$pubspec = Get-Content -LiteralPath 'pubspec.yaml' | Where-Object { $_ -match '^version:\s*([0-9]+\.[0-9]+\.[0-9]+)' } | Select-Object -First 1
if ($pubspec -match '^version:\s*([0-9]+\.[0-9]+\.[0-9]+)') { $version = $Matches[1] }
$build = 22
if ((Get-Content -LiteralPath 'pubspec.yaml' | Select-String '^version:\s*[0-9.]+\+([0-9]+)')) {
    $build = [int]$Matches[1]
}
$out = Join-Path (Resolve-Path '..\output') "release-$version"
$stage = Join-Path $PWD ("build\stage-app-" + [guid]::NewGuid().ToString('N'))
$runtimeStage = Join-Path $PWD ("build\stage-runtime-" + [guid]::NewGuid().ToString('N'))
$cacheRoot = Join-Path $PWD 'build\component-cache'
New-Item -ItemType Directory -Path "$stage\data", "$stage\docs", $runtimeStage, $out, $cacheRoot -Force | Out-Null
foreach ($file in 'Creator Agent.exe', 'flutter_windows.dll', 'license.windows_flutter.md', 'THIRD_PARTY_NOTICES.md', 'data\app.so', 'data\DeviceLogin.exe', 'data\ComputerUse.exe', 'data\icudtl.dat') {
    Copy-Item -LiteralPath "build\desktop\$file" -Destination "$stage\$file"
}
Copy-Item -LiteralPath 'build\desktop\data\flutter_assets' -Destination "$stage\data" -Recurse
Copy-Item -LiteralPath 'build\desktop\data\openclaw-plugin' -Destination "$stage\data" -Recurse
foreach ($name in 'runtime', 'openclaw', 'python', 'engines', 'ms-playwright', 'piper') {
    $src = Join-Path 'build\desktop\data' $name
    if (Test-Path -LiteralPath $src) {
        Copy-Item -LiteralPath $src -Destination $runtimeStage -Recurse
    }
}
if (-not (Test-Path -LiteralPath "$runtimeStage\runtime\node.exe") -or -not (Test-Path -LiteralPath "$runtimeStage\openclaw\openclaw.mjs")) {
    throw 'Bundled Node and OpenClaw are missing. Run tool\fetch-bundled-runtime.ps1 and tool\build-desktop.ps1 first.'
}

function Get-LongFsPath([string]$Path) {
    $full = [System.IO.Path]::GetFullPath($Path)
    if ($full.StartsWith('\\?\')) { return $full }
    if ($full.StartsWith('\\')) { return '\\?\UNC\' + $full.Substring(2) }
    return '\\?\' + $full
}

function Remove-StagedDevFiles([string]$Root) {
    $openclaw = Join-Path $Root 'openclaw'
    if (-not (Test-Path -LiteralPath $openclaw)) { $openclaw = Join-Path $Root 'data\openclaw' }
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
        if (-not (Test-TopLevelPackageDevDir $dir)) { continue }
        if (Test-InsideRuntimeCodeDir $dir) { continue }
        if (Test-ContainsRuntimeJs $dir) { continue }
        try { [System.IO.Directory]::Delete($dir, $true) } catch { }
    }
}

function Test-TopLevelPackageDevDir([string]$Dir) {
    $trimmed = $Dir.TrimEnd('\')
    $parent = [System.IO.Path]::GetDirectoryName($trimmed)
    if (-not $parent) { return $false }
    $grand = [System.IO.Path]::GetDirectoryName($parent)
    if (-not $grand) { return $false }
    $grandLeaf = [System.IO.Path]::GetFileName($grand)
    if ($grandLeaf -eq 'node_modules') { return $true }
    $great = [System.IO.Path]::GetDirectoryName($grand)
    if (-not $great) { return $false }
    return $grandLeaf.StartsWith('@') -and ([System.IO.Path]::GetFileName($great) -eq 'node_modules')
}

function Test-InsideRuntimeCodeDir([string]$Dir) {
    $norm = $Dir -replace '/', '\'
    $marker = '\node_modules\'
    $idx = $norm.ToLowerInvariant().LastIndexOf($marker)
    $tail = if ($idx -ge 0) { $norm.Substring($idx + $marker.Length) } else { $norm }
    foreach ($part in ($tail -split '\\')) {
        $name = $part.ToLowerInvariant()
        if ($name -eq 'dist' -or $name -eq 'lib' -or $name -eq 'src' -or $name -eq 'build') { return $true }
    }
    return $false
}

function Test-ContainsRuntimeJs([string]$Dir) {
    foreach ($file in [System.IO.Directory]::EnumerateFiles($Dir, '*', [System.IO.SearchOption]::AllDirectories)) {
        $name = [System.IO.Path]::GetFileName($file).ToLowerInvariant()
        if ($name.EndsWith('.js') -or $name.EndsWith('.mjs') -or $name.EndsWith('.cjs')) { return $true }
    }
    return $false
}

function Get-RuntimeContentHash([string]$Root) {
    $rootFull = [System.IO.Path]::GetFullPath($Root)
    $longRoot = Get-LongFsPath $rootFull
    $lines = New-Object System.Collections.Generic.List[string]
    foreach ($file in [System.IO.Directory]::EnumerateFiles($longRoot, '*', [System.IO.SearchOption]::AllDirectories)) {
        $plain = $file
        if ($plain.StartsWith('\\?\')) { $plain = $plain.Substring(4) }
        $rel = $plain.Substring($rootFull.Length).TrimStart('\').Replace('\', '/')
        if ($rel -eq 'MANIFEST.json') { continue }
        $sha = [System.Security.Cryptography.SHA256]::Create()
        $stream = [System.IO.File]::OpenRead((Get-LongFsPath $plain))
        try {
            $digest = ([BitConverter]::ToString($sha.ComputeHash($stream))).Replace('-', '').ToLowerInvariant()
        } finally {
            $stream.Dispose()
            $sha.Dispose()
        }
        $lines.Add(($rel.ToLowerInvariant() + ' ' + $digest))
    }
    $lines.Sort([StringComparer]::Ordinal)
    $joined = [string]::Join("`n", $lines) + "`n"
    $bytes = [Text.Encoding]::UTF8.GetBytes($joined)
    $top = [System.Security.Cryptography.SHA256]::Create()
    try {
        return ([BitConverter]::ToString($top.ComputeHash($bytes))).Replace('-', '').ToLowerInvariant()
    } finally {
        $top.Dispose()
    }
}

function Test-InstallPaths([string]$StageRoot, [string]$InstallPrefix, [int]$MaxPath) {
    $tooLong = @()
    $stageFull = [System.IO.Path]::GetFullPath($StageRoot)
    $stageLong = Get-LongFsPath $stageFull
    foreach ($entry in [System.IO.Directory]::EnumerateFileSystemEntries($stageLong, '*', [System.IO.SearchOption]::AllDirectories)) {
        $plain = $entry
        if ($plain.StartsWith('\\?\')) { $plain = $plain.Substring(4) }
        $rel = $plain.Substring($stageFull.Length).TrimStart('\')
        $full = Join-Path $InstallPrefix $rel
        if ($full.Length -gt $MaxPath) { $tooLong += "$($full.Length) $full" }
    }
    if ($tooLong.Count) {
        throw ("Payload paths exceed $MaxPath characters under the install directory:`n" + ($tooLong -join "`n"))
    }
}

Remove-StagedDevFiles $runtimeStage

$stageOpenclaw = Join-Path $runtimeStage 'openclaw'
$stageNode = Join-Path $runtimeStage 'runtime\node.exe'
$stageMjs = Join-Path $stageOpenclaw 'openclaw.mjs'
$stageDistJs = Join-Path $stageOpenclaw 'node_modules\openclaw\dist\entry.js'
$stageDistMjs = Join-Path $stageOpenclaw 'node_modules\openclaw\dist\entry.mjs'
if (-not (Test-Path -LiteralPath $stageDistJs) -and -not (Test-Path -LiteralPath $stageDistMjs)) {
    throw 'Staged OpenClaw is missing node_modules\openclaw\dist\entry.(m)js'
}
$yamlDirectives = @(Get-ChildItem -LiteralPath $stageOpenclaw -Recurse -Filter 'directives.js' -File -ErrorAction SilentlyContinue |
    Where-Object { $_.FullName -match '[\\/]yaml[\\/]dist[\\/]doc[\\/]directives\.js$' })
if ($yamlDirectives.Count -eq 0) {
    throw 'Staged OpenClaw is missing yaml\dist\doc\directives.js. Packaging cleanup must keep runtime doc folders.'
}
Push-Location $runtimeStage
try {
    $versionOut = & $stageNode $stageMjs --version 2>&1 | Out-String
    if ($LASTEXITCODE -ne 0 -or $versionOut -notmatch 'OpenClaw') {
        throw "Staged OpenClaw failed --version from the runtime folder: $versionOut"
    }
    $entry = if (Test-Path -LiteralPath $stageDistMjs) { $stageDistMjs } else { $stageDistJs }
    $entryUrl = ([Uri]$entry).AbsoluteUri
    $loadOut = & $stageNode --input-type=module -e "await import(process.argv[1]); console.log('openclaw-entry-loaded');" $entryUrl 2>&1 | Out-String
    if ($LASTEXITCODE -ne 0 -or $loadOut -notmatch 'openclaw-entry-loaded') {
        throw "Staged OpenClaw failed to load the gateway entry: $loadOut"
    }
} finally {
    Pop-Location
}

$runtimeHash = Get-RuntimeContentHash $runtimeStage
$shortHash = $runtimeHash.Substring(0, 12)
$runtimeManifest = @{
    hash = $runtimeHash
    shortHash = $shortHash
    version = $version
    node = '22.19.0'
    openclaw = '2026.6.6'
} | ConvertTo-Json
Set-Content -LiteralPath (Join-Path $runtimeStage 'MANIFEST.json') -Value $runtimeManifest -Encoding utf8
$runtimeRef = @{
    hash = $runtimeHash
    shortHash = $shortHash
    folder = "runtime-$shortHash"
} | ConvertTo-Json
Set-Content -LiteralPath (Join-Path $stage 'data\runtime-ref.json') -Value $runtimeRef -Encoding utf8

foreach ($doc in 'QUICKSTART.md', 'README.md', 'CREATOR-WORKFLOW-AUDIT.md', 'THIRD_PARTY_NOTICES.md') {
    if (Test-Path -LiteralPath $doc) { Copy-Item $doc "$stage\docs" -Force }
}
if (Test-Path -LiteralPath 'docs') {
    Copy-Item 'docs\*' "$stage\docs" -Force
}

# Conservative install prefix: 20-character user name, Local AppData, stable folder.
# App files live in app-<ver>; runtime files live in runtime-<12 hex chars>.
$maxPath = 240
Test-InstallPaths $stage "C:\Users\WWWWWWWWWWWWWWWWWWWW\AppData\Local\Programs\Creator Agent\app-$version" $maxPath
Test-InstallPaths $runtimeStage "C:\Users\WWWWWWWWWWWWWWWWWWWW\AppData\Local\Programs\Creator Agent\runtime-$shortHash" $maxPath

$cs = "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
$res = & "$PSScriptRoot\compile-windows-res.ps1"
# csc.exe error CS1565: /win32res and /win32icon cannot be combined.
# The compiled .res already contains VERSIONINFO and app_icon.ico.
$resourceFlags = if ($res) { @('/win32res:' + $res) } else { @('/win32icon:windows\runner\resources\app_icon.ico') }
$flags = $resourceFlags + @('/nologo', '/target:winexe', '/optimize+', '/platform:x64', '/r:System.IO.Compression.dll', '/r:System.IO.Compression.FileSystem.dll', '/r:Microsoft.CSharp.dll', '/r:System.Windows.Forms.dll')
$launcherArgs = $resourceFlags + @('/nologo', '/target:winexe', '/optimize+', '/platform:x64', '/r:System.Windows.Forms.dll', "/out:$stage\Launcher.exe", 'tool\StableLauncher.cs')
& $cs @launcherArgs
if ($LASTEXITCODE) { throw 'Stable launcher compilation failed' }
$updateArgs = $resourceFlags + @('/nologo', '/target:winexe', '/optimize+', '/platform:x64', '/r:System.IO.Compression.dll', '/r:System.IO.Compression.FileSystem.dll', "/out:$stage\Update.exe", 'tool\WindowsUpdate.cs')
& $cs @updateArgs
if ($LASTEXITCODE) { throw 'Update helper compilation failed' }
Copy-Item -LiteralPath 'tool\windows-long-paths.config' -Destination "$stage\Uninstall.exe.config" -Force
Copy-Item -LiteralPath 'tool\windows-long-paths.config' -Destination "$stage\Update.exe.config" -Force
$index = Join-Path $PWD 'build\files.txt'
Get-ChildItem $stage -Recurse -File | ForEach-Object { $_.FullName.Substring($stage.Length + 1) } | Set-Content -Encoding utf8 -LiteralPath $index
& $cs @flags /define:UNINSTALL "/resource:$index,files" "/out:$stage\Uninstall.exe" tool\WindowsSetup.cs
if ($LASTEXITCODE) { throw 'Uninstaller compilation failed' }

Add-Type -AssemblyName System.IO.Compression.FileSystem
$appZip = Join-Path $out "Creator-Agent-App-$version.zip"
if (Test-Path -LiteralPath $appZip) { Remove-Item -LiteralPath $appZip -Force }
[System.IO.Compression.ZipFile]::CreateFromDirectory($stage, $appZip)

$runtimeZipName = "Creator-Agent-Runtime-$shortHash.zip"
$runtimeZip = Join-Path $out $runtimeZipName
$cacheDir = Join-Path $cacheRoot $runtimeHash
$cachedZip = Join-Path $cacheDir $runtimeZipName
$runtimeRebuilt = $false
if ((Test-Path -LiteralPath $cachedZip) -and -not $env:CREATOR_AGENT_REBUILD_RUNTIME) {
    Copy-Item -LiteralPath $cachedZip -Destination $runtimeZip -Force
    Write-Output "Runtime hash $shortHash unchanged; reused cached runtime zip."
} else {
    if (Test-Path -LiteralPath $runtimeZip) { Remove-Item -LiteralPath $runtimeZip -Force }
    [System.IO.Compression.ZipFile]::CreateFromDirectory($runtimeStage, $runtimeZip)
    New-Item -ItemType Directory -Force -Path $cacheDir | Out-Null
    Copy-Item -LiteralPath $runtimeZip -Destination $cachedZip -Force
    $runtimeRebuilt = $true
    Write-Output "Runtime hash $shortHash changed; rebuilt runtime zip."
}

$appHash = (Get-FileHash -LiteralPath $appZip -Algorithm SHA256).Hash.ToLowerInvariant()
$runtimeZipHash = (Get-FileHash -LiteralPath $runtimeZip -Algorithm SHA256).Hash.ToLowerInvariant()
$appSize = (Get-Item -LiteralPath $appZip).Length
$runtimeSize = (Get-Item -LiteralPath $runtimeZip).Length
$runtimeUrl = "https://github.com/uzerkayat2004-gif/Creator-Agent-/releases/download/v$version/$runtimeZipName"
$installerManifest = @{
    hash = $runtimeHash
    shortHash = $shortHash
    file = $runtimeZipName
    url = $runtimeUrl
    sha256 = $runtimeZipHash
    size = $runtimeSize
} | ConvertTo-Json
$installerManifestPath = Join-Path $PWD 'build\installer-runtime.json'
Set-Content -LiteralPath $installerManifestPath -Value $installerManifest -Encoding utf8

$setup = Join-Path $out 'Creator-Agent-Setup.exe'
$setupArgs = $flags + @("/resource:$appZip,payload", "/resource:$installerManifestPath,manifest", "/out:$setup", 'tool\WindowsSetup.cs')
if ($env:CREATOR_AGENT_EMBED_RUNTIME -eq '1') {
    $setupArgs = $flags + @("/resource:$appZip,payload", "/resource:$runtimeZip,runtime", "/resource:$installerManifestPath,manifest", "/out:$setup", 'tool\WindowsSetup.cs')
    Write-Output 'Embedding the runtime component in the full installer.'
} else {
    Write-Output 'Fast path: installer carries the app component and fetches the runtime zip when needed.'
}
& $cs @setupArgs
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

$setupHash = (Get-FileHash -LiteralPath $setup -Algorithm SHA256).Hash.ToLowerInvariant()
$updateManifest = [ordered]@{
    version = $version
    build = $build
    app = [ordered]@{
        file = "Creator-Agent-App-$version.zip"
        sha256 = $appHash
        size = $appSize
        runtimeHash = $runtimeHash
    }
    runtime = [ordered]@{
        hash = $runtimeHash
        shortHash = $shortHash
        file = $runtimeZipName
        sha256 = $runtimeZipHash
        size = $runtimeSize
        rebuilt = $runtimeRebuilt
    }
    installer = [ordered]@{
        file = 'Creator-Agent-Setup.exe'
        sha256 = $setupHash
        size = (Get-Item -LiteralPath $setup).Length
    }
}
$updateManifestPath = Join-Path $out 'Creator-Agent-Update.json'
($updateManifest | ConvertTo-Json -Depth 6) | Set-Content -LiteralPath $updateManifestPath -Encoding utf8

$src = Join-Path $out 'Creator-Agent-Source.zip'
tar.exe -a -cf $src --exclude 'GeneratedPluginRegistrant.java' lib assets openclaw-plugin gateway tool test docs _specs .metadata .gitignore README.md CREATOR-WORKFLOW-AUDIT.md QUICKSTART.md THIRD_PARTY_NOTICES.md pubspec.yaml pubspec.lock analysis_options.yaml android/app/src android/app/build.gradle.kts android/build.gradle.kts android/gradle android/gradlew android/gradlew.bat android/settings.gradle.kts android/gradle.properties android/.gitignore windows/runner windows/.gitignore windows/CMakeLists.txt windows/flutter/CMakeLists.txt windows/flutter/generated_plugin_registrant.cc windows/flutter/generated_plugin_registrant.h windows/flutter/generated_plugins.cmake
if ($LASTEXITCODE) { throw 'Source archive failed' }
Get-FileHash -LiteralPath $setup, $appZip, $runtimeZip, $updateManifestPath, $src -Algorithm SHA256 | ForEach-Object { $_.Hash.ToLower() + '  ' + (Split-Path $_.Path -Leaf) } | Set-Content "$out\SHA256SUMS"
Copy-Item "$out\SHA256SUMS" "$out\SHA256SUMS.txt" -Force
Write-Output ("App zip {0:N1} MB" -f ($appSize / 1MB))
Write-Output $setup
Write-Output $appZip
Write-Output $runtimeZip
Write-Output $updateManifestPath
