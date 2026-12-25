$ErrorActionPreference='Stop'
Set-Location (Join-Path $PSScriptRoot '..')
$version='0.1.0'
$folder="Creator-Agent-$version-Windows"
$out=Join-Path (Resolve-Path '..\output') "release-$version"
$desktop=Join-Path $out $folder
New-Item -ItemType Directory -Path "$desktop\data" -Force | Out-Null
foreach($file in 'Creator Agent.exe','flutter_windows.dll','license.windows_flutter.md','data\app.so','data\icudtl.dat'){
    Copy-Item -LiteralPath "build\desktop\$file" -Destination "$desktop\$file" -Force
}
Copy-Item -LiteralPath 'build\desktop\data\flutter_assets' -Destination "$desktop\data" -Recurse -Force
Copy-Item 'build\windows-smoke.png' "$out\Windows-preview.png" -Force
Copy-Item 'QUICKSTART.md' "$desktop\QUICKSTART.md" -Force
Copy-Item 'QUICKSTART.md' $out -Force
$apk=Join-Path $out "Creator-Agent-$version-Android-arm64.apk"
Copy-Item -LiteralPath 'build\app\outputs\flutter-apk\app-release.apk' -Destination $apk -Force
$zip=Join-Path $out "$folder.zip"
tar.exe -a -cf $zip -C $out $folder
if($LASTEXITCODE){throw 'Could not create archive'}
$hashes=Get-FileHash -LiteralPath $zip,$apk -Algorithm SHA256
$hashes | ForEach-Object { $_.Hash.ToLower() + '  ' + (Split-Path $_.Path -Leaf) } | Set-Content "$out\SHA256SUMS.txt"
Write-Output $out

