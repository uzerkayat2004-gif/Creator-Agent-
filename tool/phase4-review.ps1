# Build a disposable Windows review distribution without modifying the production host.
param([switch]$Phase5)
$ErrorActionPreference='Stop'
Set-Location (Join-Path $PSScriptRoot '..')
$build = Join-Path $PWD 'build'
if (!(Test-Path -LiteralPath "$build\bundled-runtime\MANIFEST.json")) { throw 'Provide the matching bundled runtime first.' }
$hostName = if ($Phase5) { 'Phase5Host.cs' } else { 'Phase4Host.cs' }
$target = if ($Phase5) { 'phase5-review' } else { 'phase34-review' }
$hostFile = Join-Path $build $hostName
$hostSource = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'WindowsHost.cs'))
$hostSource = $hostSource.Replace('Environment.GetEnvironmentVariable("CREATOR_AGENT_INSTANCE") ?? ""','"_Phase34_IsolatedReview"')
$hostSource = $hostSource.Replace('Creator Agent - Phase 3 Windows Closeout (ef3f0d6)','Creator Agent - Phases 3 + 4 | Local review')
$hostSource = $hostSource.Replace('"UzerKayat.CreatorAgent"','"UzerKayat.CreatorAgent.Phase34"')
$start = @'
    static void Main(string[] args) {
        var profile = System.IO.Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "CreatorAgent-Phase34-Review");
        System.IO.Directory.CreateDirectory(profile);
        foreach (var key in new [] {"USERPROFILE","HOME","APPDATA","LOCALAPPDATA"}) Environment.SetEnvironmentVariable(key, profile);
        Environment.SetEnvironmentVariable("CREATOR_AGENT_PHASE4_REVIEW","1");
'@
$hostSource = $hostSource.Replace('    static void Main(string[] args) {',$start)
if (!$hostSource.Contains('CREATOR_AGENT_PHASE4_REVIEW') -or !$hostSource.Contains('"_Phase34_IsolatedReview"')) {throw 'Check isolation against new host'}
if ($Phase5) {
    $hostSource = $hostSource.Replace('Phase34','Phase5').Replace('Phases 3 + 4','Phase 5').Replace('CREATOR_AGENT_PHASE4_REVIEW','CREATOR_AGENT_PHASE5_REVIEW')
    if (!$hostSource.Contains('"_Phase5_IsolatedReview"') -or !$hostSource.Contains('CreatorAgent-Phase5-Review')) {throw 'Check Phase 5 isolation'}
}
[IO.File]::WriteAllText($hostFile,$hostSource)
$builder = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'build-desktop.ps1'))
$builder = $builder.Replace("'tool\WindowsHost.cs'", "'build\Phase4Host.cs'").Replace("'build\desktop'", "'build\phase34-review'")
$builder = $builder.Replace('$PSScriptRoot\compile-windows-res.ps1',"$PSScriptRoot\compile-windows-res.ps1")
if (!$builder.Contains("'build\Phase4Host.cs'") -or !$builder.Contains("'build\phase34-review'")) {throw 'Check Windows builder paths'}
$builder = $builder.Replace('Phase4Host.cs',$hostName).Replace('phase34-review',$target)
[IO.File]::WriteAllText("$build\$target-build.ps1",$builder)
& "$build\$target-build.ps1"
