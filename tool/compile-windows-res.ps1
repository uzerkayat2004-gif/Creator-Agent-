# Compile the Win32 version and icon resource when rc.exe is available.
# Without the Windows SDK, fall back to the committed tool\windows-version.res
# so csc /win32res still stamps FileDescription, ProductName, CompanyName, and the app icon.
param(
    [string]$OutRes = ''
)
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')
if (-not $OutRes) {
    $OutRes = Join-Path $PWD 'build\windows-version.res'
}
New-Item -ItemType Directory -Force -Path (Split-Path $OutRes) | Out-Null
$candidates = @()
$cmd = Get-Command rc.exe -ErrorAction SilentlyContinue
if ($cmd) { $candidates += $cmd.Source }
$kits = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10\bin'
if (Test-Path -LiteralPath $kits) {
    $candidates += Get-ChildItem -LiteralPath $kits -Recurse -Filter rc.exe -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -match '\\x64\\rc\.exe$' } |
        Sort-Object FullName -Descending |
        ForEach-Object { $_.FullName }
}
$rc = $candidates | Select-Object -First 1
if ($rc) {
    # rc.exe needs Windows Kits include paths when invoked outside a VS Developer Prompt.
    $rcArgs = @('/nologo', '/i', $PWD)
    $kitsRoot = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10'
    $includeDirs = @()
    if ($rc -match 'Windows Kits\\10\\bin\\([^\\]+)\\x64\\rc\.exe$') {
        $sdkVer = $Matches[1]
        foreach ($sub in 'um', 'shared', 'ucrt') {
            $inc = Join-Path $kitsRoot "Include\$sdkVer\$sub"
            if (Test-Path -LiteralPath $inc) { $includeDirs += $inc }
        }
    }
    if ($includeDirs.Count -eq 0 -and (Test-Path -LiteralPath (Join-Path $kitsRoot 'Include'))) {
        $latestInc = Get-ChildItem -LiteralPath (Join-Path $kitsRoot 'Include') -Directory -ErrorAction SilentlyContinue |
            Sort-Object Name -Descending |
            Select-Object -First 1
        if ($latestInc) {
            foreach ($sub in 'um', 'shared', 'ucrt') {
                $inc = Join-Path $latestInc.FullName $sub
                if (Test-Path -LiteralPath $inc) { $includeDirs += $inc }
            }
        }
    }
    foreach ($inc in $includeDirs) {
        $rcArgs += @('/i', $inc)
    }
    $rcArgs += @('/fo', $OutRes, (Join-Path $PWD 'tool\windows-version.rc'))
    # rc.exe resolves ICON paths from the current directory (the repo root).
    & $rc @rcArgs
    if ($LASTEXITCODE) { throw 'Windows version resource compile failed' }
    Write-Output $OutRes
    return
}
$prebuilt = Join-Path $PWD 'tool\windows-version.res'
if (Test-Path -LiteralPath $prebuilt) {
    Copy-Item -LiteralPath $prebuilt -Destination $OutRes -Force
    Write-Warning 'rc.exe is missing. Using the committed tool\windows-version.res.'
    Write-Output $OutRes
    return
}
Write-Warning 'rc.exe is missing and tool\windows-version.res is absent. Executables keep assembly version attributes only.'
return $null
