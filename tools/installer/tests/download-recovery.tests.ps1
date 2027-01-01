param([string]$FixtureParent)
if ([Environment]::OSVersion.Platform -ne 'Win32NT') { return }
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\portable-paths.ps1')
. (Join-Path $PSScriptRoot '..\portable-update.ps1')
$root = [IO.Directory]::CreateDirectory((Join-Path $FixtureParent 'recovery')).FullName
$stage = [IO.Directory]::CreateDirectory((Join-Path $root '.appsandbox-download\stage')).FullName
$scratch = [IO.Path]::GetDirectoryName($stage)
$receipt = Join-Path $scratch 'owner.txt'
$file = Join-Path $stage 'partial.bin'
[IO.File]::WriteAllText($file, 'partial')
$refused = $false
try { Recover-PortableDownload $root } catch { $refused = $_.Exception.Message -like '*unrecognized directory*' }
if (!$refused -or ![IO.File]::Exists($file)) { throw 'Recovery removed unrecognized staging data.' }
[IO.File]::WriteAllText($receipt, 'AppSandbox portable download v1')
$lease = Open-PortableDownloadLease $root
try {
    Recover-PortableDownload $root
    if (![IO.File]::Exists($file)) { throw 'Recovery removed an active download.' }
} finally { $lease.Dispose() }
Recover-PortableDownload $root
if (@(Get-ChildItem -Force -LiteralPath $root).Count) { throw 'Abandoned download data was left behind.' }
Write-Host 'Interrupted portable download recovery and active download exclusion passed.'
