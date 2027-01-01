param([string]$Zip, [string]$FixtureParent)
if ([Environment]::OSVersion.Platform -ne 'Win32NT') { return }
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\portable-paths.ps1')
. (Join-Path $PSScriptRoot '..\portable-update.ps1')
Add-Type -AssemblyName System.IO.Compression.FileSystem
$inputFile = Get-Item -LiteralPath $Zip
if ($inputFile.Name -notmatch '^AppSandbox-(\d+\.\d+\.\d+)-win-(x64|arm64)\.zip$') { throw 'Unexpected release name.' }
$version = [version]$Matches[1]
$platform = $Matches[2]
$cases = @{
    traversal = '../escaped.txt'; cache = 'cuda/local.bin'; duplicate = 'web/index.html'
    unowned = 'resources/surprise.dat'; alternateStream = 'web/index.html:data'
}
foreach ($case in @($cases.Keys) + @('digest','architecture','version','missing-manifest')) {
    $dir = [IO.Directory]::CreateDirectory((Join-Path $FixtureParent "archive-$case")).FullName
    $stage = [IO.Directory]::CreateDirectory((Join-Path $dir 'stage')).FullName
    $copy = Join-Path $dir 'candidate.zip'
    [IO.File]::Copy($inputFile.FullName, $copy)
    if ($cases.ContainsKey($case) -or $case -eq 'missing-manifest') {
        $archive = [IO.Compression.ZipFile]::Open($copy, 'Update')
        try {
            if ($case -eq 'missing-manifest') { $archive.GetEntry('portable-release.json').Delete() }
            else { [void]$archive.CreateEntry($cases[$case]) }
        } finally { $archive.Dispose() }
    }
    $temp = [pscustomobject]@{ Version = $version; Hash = (Get-FileHash -LiteralPath $copy).Hash }
    $cfg = [pscustomobject]@{ Platform = $platform }
    if ($case -eq 'digest') { $temp.Hash = '0' * 64 }
    if ($case -eq 'architecture') { $cfg.Platform = if ($platform -eq 'x64') { 'arm64' } else { 'x64' } }
    if ($case -eq 'version') { $temp.Version = [version]'255.255.65535' }
    $blocked = $false
    try { [void](Expand-PortableRelease $copy $stage $temp $cfg) } catch { $blocked = $true }
    if (!$blocked -or [IO.File]::Exists((Join-Path $dir 'escaped.txt'))) { throw "Unsafe archive accepted: $case" }
}
Write-Host 'Portable archive integrity, ownership, version, architecture and path rejection passed.'
