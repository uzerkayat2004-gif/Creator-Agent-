# Download pinned Windows engines into build\bundled-runtime.
# These binaries are not committed. Re-run this script before a release build.
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')

$NodeVersion = '22.19.0'
$OpenClawVersion = '2026.6.6'
$PythonVersion = '3.12.8'
$WhisperModel = 'ggml-small.bin'

$dest = Join-Path $PWD 'build\bundled-runtime'
$cache = Join-Path $PWD 'build\runtime-cache'
New-Item -ItemType Directory -Force -Path $dest, $cache | Out-Null

function Get-File($Url, $OutFile) {
    if (Test-Path -LiteralPath $OutFile) { return }
    Write-Host "Downloading $Url"
    Invoke-WebRequest -Uri $Url -OutFile $OutFile -UseBasicParsing
}

function Expand-Zip($Zip, $Target) {
    if (Test-Path -LiteralPath $Target) { Remove-Item -LiteralPath $Target -Recurse -Force }
    New-Item -ItemType Directory -Force -Path $Target | Out-Null
    Expand-Archive -LiteralPath $Zip -DestinationPath $Target -Force
}

# Node.js LTS Windows x64
$nodeZip = Join-Path $cache "node-v$NodeVersion-win-x64.zip"
Get-File "https://nodejs.org/dist/v$NodeVersion/node-v$NodeVersion-win-x64.zip" $nodeZip
$nodeExtract = Join-Path $cache "node-v$NodeVersion-win-x64"
Expand-Zip $nodeZip $nodeExtract
$nodeSrc = Get-ChildItem $nodeExtract -Directory | Select-Object -First 1
$runtimeDir = Join-Path $dest 'runtime'
New-Item -ItemType Directory -Force -Path $runtimeDir | Out-Null
Copy-Item (Join-Path $nodeSrc.FullName 'node.exe') (Join-Path $runtimeDir 'node.exe') -Force

# OpenClaw pinned next to the bundled Node
$openclawDir = Join-Path $dest 'openclaw'
New-Item -ItemType Directory -Force -Path $openclawDir | Out-Null
$npm = Join-Path $nodeSrc.FullName 'npm.cmd'
& $npm install --prefix $openclawDir "openclaw@$OpenClawVersion" --omit=dev
if ($LASTEXITCODE) { throw 'OpenClaw npm install failed' }
$mjs = Get-ChildItem $openclawDir -Recurse -Filter 'openclaw.mjs' | Select-Object -First 1
if (-not $mjs) { throw 'openclaw.mjs was not found after npm install' }
Copy-Item $mjs.FullName (Join-Path $openclawDir 'openclaw.mjs') -Force

# Embeddable CPython
$pyZip = Join-Path $cache "python-$PythonVersion-embed-amd64.zip"
Get-File "https://www.python.org/ftp/python/$PythonVersion/python-$PythonVersion-embed-amd64.zip" $pyZip
$pythonDir = Join-Path $dest 'python'
Expand-Zip $pyZip $pythonDir
$pth = Get-ChildItem $pythonDir -Filter 'python*._pth' | Select-Object -First 1
if ($pth) {
    $text = Get-Content $pth.FullName
    $text = $text | ForEach-Object { if ($_ -eq '#import site') { 'import site' } else { $_ } }
    if ($text -notcontains 'Lib\site-packages') { $text += 'Lib\site-packages' }
    Set-Content -LiteralPath $pth.FullName -Value $text -Encoding ascii
}
New-Item -ItemType Directory -Force -Path (Join-Path $pythonDir 'Lib\site-packages') | Out-Null

# FFmpeg LGPL shared build (BtbN). GPL builds that include libx264 need a source offer.
$ffmpegZip = Join-Path $cache 'ffmpeg-lgpl-win64.zip'
Get-File 'https://github.com/BtbN/FFmpeg-Builds/releases/download/latest/ffmpeg-master-latest-win64-lgpl-shared.zip' $ffmpegZip
$ffmpegExtract = Join-Path $cache 'ffmpeg-lgpl'
Expand-Zip $ffmpegZip $ffmpegExtract
$ffmpegBin = Get-ChildItem $ffmpegExtract -Recurse -Filter 'ffmpeg.exe' | Select-Object -First 1
$engines = Join-Path $dest 'engines'
New-Item -ItemType Directory -Force -Path $engines | Out-Null
Copy-Item $ffmpegBin.FullName (Join-Path $engines 'ffmpeg.exe') -Force
$ffprobe = Get-ChildItem $ffmpegExtract -Recurse -Filter 'ffprobe.exe' | Select-Object -First 1
Copy-Item $ffprobe.FullName (Join-Path $engines 'ffprobe.exe') -Force
Get-ChildItem $ffmpegBin.DirectoryName -Filter '*.dll' | ForEach-Object {
    Copy-Item $_.FullName $engines -Force
}

# Playwright Chromium via the bundled Node
$pwDir = Join-Path $dest 'ms-playwright'
$env:PLAYWRIGHT_BROWSERS_PATH = $pwDir
& (Join-Path $runtimeDir 'node.exe') (Join-Path $nodeSrc.FullName 'node_modules\npm\bin\npx-cli.js') --yes playwright install chromium
if ($LASTEXITCODE) { throw 'Playwright Chromium install failed' }

# whisper.cpp Windows binary + small model
$whisperZip = Join-Path $cache 'whisper-bin-x64.zip'
Get-File 'https://github.com/ggerganov/whisper.cpp/releases/download/v1.7.6/whisper-bin-x64.zip' $whisperZip
$whisperExtract = Join-Path $cache 'whisper'
Expand-Zip $whisperZip $whisperExtract
$whisperExe = Get-ChildItem $whisperExtract -Recurse -Include 'whisper-cli.exe','main.exe' | Select-Object -First 1
if ($whisperExe) { Copy-Item $whisperExe.FullName (Join-Path $engines 'whisper-cli.exe') -Force }
$modelPath = Join-Path $engines $WhisperModel
Get-File "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/$WhisperModel" $modelPath

# Piper Windows voice (MIT) as the bundled offline TTS fallback
$piperZip = Join-Path $cache 'piper_windows_amd64.zip'
Get-File 'https://github.com/rhasspy/piper/releases/download/2023.11.14-2/piper_windows_amd64.zip' $piperZip
$piperExtract = Join-Path $dest 'piper'
Expand-Zip $piperZip $piperExtract
$voice = Join-Path $engines 'en_US-lessac-medium.onnx'
Get-File 'https://huggingface.co/rhasspy/piper-voices/resolve/main/en/en_US/lessac/medium/en_US-lessac-medium.onnx' $voice
Get-File 'https://huggingface.co/rhasspy/piper-voices/resolve/main/en/en_US/lessac/medium/en_US-lessac-medium.onnx.json' "$voice.json"

# Python packages used by remaining helpers
$py = Join-Path $pythonDir 'python.exe'
$getPip = Join-Path $cache 'get-pip.py'
Get-File 'https://bootstrap.pypa.io/get-pip.py' $getPip
& $py $getPip --no-warn-script-location
& $py -m pip install --no-warn-script-location pillow pypdf playwright
if ($LASTEXITCODE) { throw 'Python package install failed' }

$manifest = @{
    node = $NodeVersion
    openclaw = $OpenClawVersion
    python = $PythonVersion
    whisperModel = $WhisperModel
    fetchedAt = (Get-Date).ToString('o')
} | ConvertTo-Json
Set-Content -LiteralPath (Join-Path $dest 'MANIFEST.json') -Value $manifest -Encoding utf8
Write-Output $dest
