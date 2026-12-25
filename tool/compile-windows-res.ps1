# Compile the Win32 version resource when rc.exe is available.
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
if (-not $rc) {
    Write-Warning 'rc.exe is missing. Executables keep assembly version attributes only.'
    return $null
}
& $rc /nologo /fo $OutRes (Join-Path $PWD 'tool\windows-version.rc')
if ($LASTEXITCODE) { throw 'Windows version resource compile failed' }
Write-Output $OutRes
