$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')
$cs = "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
$wpf = Join-Path (Split-Path $cs) 'WPF'
New-Item -ItemType Directory -Force -Path build | Out-Null
& $cs /nologo /target:exe /platform:x64 /main:TestComputerUse /out:build\ComputerSmoke.exe "/r:$wpf\UIAutomationClient.dll" "/r:$wpf\UIAutomationTypes.dll" "/r:$wpf\WindowsBase.dll" /r:System.Web.Extensions.dll tool\ComputerUse.cs test\computer_use_smoke.cs
if ($LASTEXITCODE) {throw "Smoke test compile failed"}
& .\build\ComputerSmoke.exe
if ($LASTEXITCODE) {throw "Computer control check failed"}
