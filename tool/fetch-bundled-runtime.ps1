# Download pinned Windows engines into build\bundled-runtime.
# These binaries are not committed. Re-run this script before a release build.
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')

$PythonVersion = '3.12.8'
$WhisperModel = 'ggml-small.bin'

$dest = Join-Path $PWD 'build\bundled-runtime'
$cache = Join-Path $PWD 'build\runtime-cache'
New-Item -ItemType Directory -Force -Path $dest, $cache | Out-Null

function Get-File($Url, $OutFile) {
    if (Test-Path -LiteralPath $OutFile) { return }
    Write-Host "Downloading $Url"
    # A partial file must never look finished, and curl can resume it.
    $part = "$OutFile.part"
    & curl.exe -fL --retry 5 --retry-delay 3 -C - -sS -o $part $Url
    if ($LASTEXITCODE) { throw "Download failed: $Url" }
    Move-Item -LiteralPath $part -Destination $OutFile -Force
}

function Expand-Zip($Zip, $Target) {
    if (Test-Path -LiteralPath $Target) { Remove-Item -LiteralPath $Target -Recurse -Force }
    New-Item -ItemType Directory -Force -Path $Target | Out-Null
    Expand-Archive -LiteralPath $Zip -DestinationPath $Target -Force
}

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

# whisper.cpp Windows binary + small model
$whisperZip = Join-Path $cache 'whisper-bin-x64.zip'
Get-File 'https://github.com/ggerganov/whisper.cpp/releases/download/v1.7.6/whisper-bin-x64.zip' $whisperZip
$whisperExtract = Join-Path $cache 'whisper'
Expand-Zip $whisperZip $whisperExtract
$whisperExe = Get-ChildItem $whisperExtract -Recurse -File -Filter 'whisper-cli.exe' | Select-Object -First 1
if (-not $whisperExe) { throw 'Missing whisper-cli.exe in the Whisper archive' }
foreach ($file in 'whisper-cli.exe', 'whisper.dll', 'ggml.dll', 'ggml-base.dll', 'ggml-cpu.dll') {
    Copy-Item -LiteralPath (Join-Path $whisperExe.DirectoryName $file) -Destination $engines -Force
}
$modelPath = Join-Path $engines $WhisperModel
Get-File "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/$WhisperModel" $modelPath

# Piper Windows voice (MIT) as the bundled offline TTS fallback
$piperZip = Join-Path $cache 'piper_windows_amd64.zip'
Get-File 'https://github.com/rhasspy/piper/releases/download/2023.11.14-2/piper_windows_amd64.zip' $piperZip
$piperExtract = Join-Path $dest 'piper'
Expand-Zip $piperZip $piperExtract
$piperDir = Join-Path $piperExtract 'piper'
foreach ($file in 'vcruntime140.dll', 'vcruntime140_1.dll') {
    foreach ($target in $engines, $piperDir) {
        Copy-Item -LiteralPath (Join-Path $pythonDir $file) -Destination $target -Force
    }
}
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

# Chromium for the shared browser, installed by the Playwright just added
$env:PLAYWRIGHT_BROWSERS_PATH = Join-Path $dest 'ms-playwright'
& $py -m playwright install chromium
if ($LASTEXITCODE) { throw 'Playwright Chromium install failed' }

$manifest = @{
    python = $PythonVersion
    whisperModel = $WhisperModel
    fetchedAt = (Get-Date).ToString('o')
} | ConvertTo-Json
Set-Content -LiteralPath (Join-Path $dest 'MANIFEST.json') -Value $manifest -Encoding utf8
Write-Output $dest
