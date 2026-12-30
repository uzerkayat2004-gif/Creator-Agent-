# Build a disposable Windows review distribution without modifying the production host.
$ErrorActionPreference='Stop'
Set-Location (Join-Path $PSScriptRoot '..')
$build = Join-Path $PWD 'build'
if (!(Test-Path -LiteralPath "$build\bundled-runtime\MANIFEST.json")) { throw 'Provide the matching bundled runtime first.' }
$hostFile = Join-Path $build 'Phase4Host.cs'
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
[IO.File]::WriteAllText($hostFile,$hostSource)
$builder = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'build-desktop.ps1'))
$builder = $builder.Replace("'tool\WindowsHost.cs'", "'build\Phase4Host.cs'").Replace("'build\desktop'", "'build\phase34-review'")
$builder = $builder.Replace('$PSScriptRoot\compile-windows-res.ps1',"$PSScriptRoot\compile-windows-res.ps1")
if (!$builder.Contains("'build\Phase4Host.cs'") -or !$builder.Contains("'build\phase34-review'")) {throw 'Check Windows builder paths'}
[IO.File]::WriteAllText("$build\review-build.ps1",$builder)
& "$build\review-build.ps1"
