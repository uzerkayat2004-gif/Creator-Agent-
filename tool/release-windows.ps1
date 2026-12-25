$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')
$version = '0.14.0'
$out = Join-Path (Resolve-Path '..\output') "release-$version"
$stage = Join-Path $PWD ("build\stage-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path "$stage\data", $out -Force | Out-Null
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
foreach ($doc in 'CREATOR-WORKFLOW-AUDIT.md', 'QUICKSTART.md', 'README.md') {
    if (Test-Path -LiteralPath $doc) {
        Copy-Item $doc $stage
        Copy-Item $doc $out -Force
    }
}
$index = Join-Path $PWD 'build\files.txt'
Get-ChildItem $stage -Recurse -File | ForEach-Object { $_.FullName.Substring($stage.Length + 1) } | Set-Content -Encoding utf8 -LiteralPath $index
$cs = "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
$flags = @('/nologo', '/target:winexe', '/optimize+', '/platform:x64', '/win32icon:windows\runner\resources\app_icon.ico', '/r:System.IO.Compression.dll', '/r:Microsoft.CSharp.dll')
& $cs @flags /define:UNINSTALL "/resource:$index,files" "/out:$stage\Uninstall.exe" tool\WindowsSetup.cs
if ($LASTEXITCODE) { throw 'Uninstaller compilation failed' }
Add-Type -AssemblyName System.IO.Compression.FileSystem
$zip = "$stage.zip"
[System.IO.Compression.ZipFile]::CreateFromDirectory($stage, $zip)
$setup = Join-Path $out 'Creator-Agent-Setup.exe'
& $cs @flags "/resource:$zip,payload" "/out:$setup" tool\WindowsSetup.cs
if ($LASTEXITCODE) { throw 'Installer compilation failed' }
$src = Join-Path $out 'Creator-Agent-Source.zip'
tar.exe -a -cf $src --exclude 'GeneratedPluginRegistrant.java' lib assets openclaw-plugin gateway tool test docs _specs .metadata .gitignore README.md CREATOR-WORKFLOW-AUDIT.md QUICKSTART.md THIRD_PARTY_NOTICES.md pubspec.yaml pubspec.lock analysis_options.yaml android/app/src android/app/build.gradle.kts android/build.gradle.kts android/gradle android/gradlew android/gradlew.bat android/settings.gradle.kts android/gradle.properties android/.gitignore windows/runner windows/.gitignore windows/CMakeLists.txt windows/flutter/CMakeLists.txt windows/flutter/generated_plugin_registrant.cc windows/flutter/generated_plugin_registrant.h windows/flutter/generated_plugins.cmake
if ($LASTEXITCODE) { throw 'Source archive failed' }
Get-FileHash -LiteralPath $setup, $src -Algorithm SHA256 | ForEach-Object { $_.Hash.ToLower() + '  ' + (Split-Path $_.Path -Leaf) } | Set-Content "$out\SHA256SUMS.txt"
Write-Output $setup
