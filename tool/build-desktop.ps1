$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')
$flutter = (Get-Command flutter.bat).Source
$engine = Join-Path (Split-Path $flutter) 'cache\artifacts\engine'
$runtime = Join-Path $engine 'windows-x64-release'
$dest = Join-Path $PWD 'build\desktop'
$assets = Join-Path $dest 'data'
$pluginDest = Join-Path $assets 'openclaw-plugin'
New-Item -ItemType Directory -Force -Path $assets, $pluginDest | Out-Null
& $flutter assemble "--output=$assets" -dTargetPlatform=windows-x64 -dBuildMode=release "-dTargetFile=lib/main.dart" -dTreeShakeIcons=false release_bundle_windows-x64_assets
if ($LASTEXITCODE) { throw 'Flutter assemble failed' }
Copy-Item "$assets\windows\app.so" "$assets\app.so" -Force
Copy-Item "$engine\windows-x64\icudtl.dat" $assets -Force
Copy-Item "$runtime\flutter_windows.dll" $dest -Force
Copy-Item "$runtime\license.windows_flutter.md" $dest -Force
Copy-Item 'THIRD_PARTY_NOTICES.md' $dest -Force
# Bundle the verified OpenClaw Creator Agent tool plugin (no secrets, no node_modules).
Copy-Item 'openclaw-plugin\package.json' $pluginDest -Force
Copy-Item 'openclaw-plugin\openclaw.plugin.json' $pluginDest -Force
Copy-Item 'openclaw-plugin\index.mjs' $pluginDest -Force
Copy-Item 'openclaw-plugin\antigravity.mjs' $pluginDest -Force
Copy-Item 'openclaw-plugin\creator_toolkit.py' $pluginDest -Force
Copy-Item 'openclaw-plugin\browser_service.py' $pluginDest -Force
$bundled = Join-Path $PWD 'build\bundled-runtime'
if (Test-Path -LiteralPath $bundled) {
    foreach ($name in 'runtime', 'openclaw', 'python', 'engines', 'ms-playwright', 'piper') {
        $src = Join-Path $bundled $name
        if (Test-Path -LiteralPath $src) {
            # Copy-Item nests the source inside an existing destination folder
            # (data\runtime\runtime, data\piper\piper\piper, ...), which doubled
            # the bundled runtime on every rebuild. Replace the destination instead.
            $target = Join-Path $assets $name
            if (Test-Path -LiteralPath $target) {
                $existing = Get-Item -LiteralPath $target -Force
                if ($existing.Attributes -band [IO.FileAttributes]::ReparsePoint) {
                    # Remove only the link itself, never what it points at.
                    [IO.Directory]::Delete($existing.FullName, $false)
                } else {
                    Remove-Item -LiteralPath $target -Recurse -Force
                }
            }
            Copy-Item -LiteralPath $src -Destination $target -Recurse -Force
        }
    }
    if (Test-Path (Join-Path $bundled 'MANIFEST.json')) {
        Copy-Item (Join-Path $bundled 'MANIFEST.json') (Join-Path $assets 'runtime-manifest.json') -Force
    }
} else {
    Write-Warning 'build\bundled-runtime is missing. Run tool\fetch-bundled-runtime.ps1 before a zero-setup release.'
}
$cs = "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
$res = & "$PSScriptRoot\compile-windows-res.ps1"
$resourceFlags = if ($res) { @('/win32res:' + $res) } else { @('/win32icon:windows\runner\resources\app_icon.ico') }
# PowerShell unwraps the single flag above. Keep it an array when splatting csc.
$wpf = Join-Path (Split-Path $cs) 'WPF'
$playerRefs = @('WindowsFormsIntegration', 'PresentationCore', 'PresentationFramework', 'WindowsBase' | ForEach-Object { "/r:$wpf\$_.dll" }) + '/r:System.Xaml.dll'
$hostArgs = @($resourceFlags) + $playerRefs + @('/nologo', '/target:winexe', '/optimize+', '/platform:x64', "/out:$dest\Creator Agent.exe", 'tool\WindowsHost.cs')
& $cs @hostArgs
if ($LASTEXITCODE) { throw 'Windows launcher build failed' }
& $cs /nologo /target:exe /optimize+ /platform:x64 "/out:$assets\DeviceLogin.exe" tool\DeviceLogin.cs
if ($LASTEXITCODE) { throw 'Windows login helper build failed' }
& $cs /nologo /target:exe /optimize+ /platform:x64 "/out:$assets\ComputerUse.exe" "/r:$wpf\UIAutomationClient.dll" "/r:$wpf\UIAutomationTypes.dll" "/r:$wpf\WindowsBase.dll" /r:System.Web.Extensions.dll tool\ComputerUse.cs
if ($LASTEXITCODE) { throw 'Windows computer-use helper build failed' }
Write-Output $dest
