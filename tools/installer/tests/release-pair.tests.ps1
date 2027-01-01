param([string]$Msi, [string]$Zip, [string]$FixtureParent, [string]$AdministrativeImage)
if ([Environment]::OSVersion.Platform -ne 'Win32NT') { return }
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\portable-paths.ps1')
. (Join-Path $PSScriptRoot '..\portable-update.ps1')
. (Join-Path $PSScriptRoot '..\portable-transaction.ps1')
Add-Type -AssemblyName System.IO.Compression.FileSystem
$Zip = (Get-Item -LiteralPath $Zip).FullName
if ([IO.Path]::GetFileName($Zip) -notmatch '^AppSandbox-(\d+\.\d+\.\d+)-win-(x64|arm64)\.zip$') { throw 'Unexpected release name.' }
$version = [version]$Matches[1]
$arch = $Matches[2]
$candidate = [pscustomobject]@{ Version=$version; Hash=(Get-FileHash -LiteralPath $Zip).Hash }
$config = [pscustomobject]@{ Platform=$arch }
$root = [IO.Directory]::CreateDirectory((Join-Path $FixtureParent 'live')).FullName
$release = Expand-PortableRelease $Zip $root $candidate $config
$hostPath = Join-Path $root 'AppSandbox.exe'
$hostInfo = (Get-Item -LiteralPath $hostPath).VersionInfo
$caption = "App Sandbox v$($hostInfo.ProductMajorPart).$($hostInfo.ProductMinorPart).$($hostInfo.ProductBuildPart)"
$imageText = [Text.Encoding]::Unicode.GetString([IO.File]::ReadAllBytes($hostPath))
if ($caption -cne "App Sandbox v$version" -or !$imageText.Contains($caption + [char]0)) {
    throw "Packaged Windows host does not contain the expected title bar caption '$caption'."
}
Write-Host "Packaged Windows title bar caption matches the product and release versions: $caption"
foreach ($script in $portableScripts) {
    if ((Get-FileHash -LiteralPath (Join-Path $PSScriptRoot "..\$script")).Hash -ne $release.Files[$script]) {
        throw "Packaged script differs from this checkout: $script"
    }
}
& (Join-Path $PSScriptRoot 'entrypoint.tests.ps1') -Root $root -Version $version -Platform $arch -Kind zip
& (Join-Path $PSScriptRoot 'update-package.tests.ps1') -Msi $Msi -Version $version -Platform $arch
if ($AdministrativeImage) {
    $msiRoot = Join-Path $AdministrativeImage 'PFiles64\AppSandbox'
    & (Join-Path $PSScriptRoot 'entrypoint.tests.ps1') -Root (Get-Item -LiteralPath $msiRoot).FullName -Version $version -Platform $arch -Kind msi
    $common = @($release.Files.Keys | Where-Object { $_ -notin 'portable-release.json','portable-update.ps1','portable-paths.ps1','portable-transaction.ps1' })
    if (@(Get-ChildItem -LiteralPath $msiRoot -File -Recurse).Count -ne $common.Count) { throw 'Unexpected MSI file count.' }
    foreach ($name in $common) {
        if ((Get-FileHash -LiteralPath (Join-Path $msiRoot $name)).Hash -ne $release.Files[$name]) { throw "ZIP/MSI disagree: $name" }
    }
    Write-Host "$($common.Count) common release files are byte-identical in ZIP and MSI."
}
# Exercise the installation path against real package bytes. Isolate only the
# transport and the workstation-wide host lock; the filesystem transaction is real.
$manifest = [IO.File]::ReadAllText((Join-Path $root 'portable-release.json')) | ConvertFrom-Json
$manifest.version = '0.0.0'
$changed = $manifest.files | Where-Object path -eq 'headless-api/asb.py'
[IO.File]::WriteAllText((Join-Path $root $changed.path), 'previous release fixture')
$changed.sha256 = (Get-FileHash -LiteralPath (Join-Path $root $changed.path)).Hash
[IO.File]::WriteAllText((Join-Path $root 'portable-release.json'), ($manifest | ConvertTo-Json -Depth 4))
foreach ($cache in 'cuda','d3dlayers') {
    $dir = [IO.Directory]::CreateDirectory((Join-Path $root $cache)).FullName
    [IO.File]::WriteAllText((Join-Path $dir 'sentinel'), $cache)
}
function Save-UpdatePackage($Candidate, $Path) { [IO.File]::Copy($script:fixtureZip, $Path) }
function Enter-PortableMaintenance { [Threading.Mutex]::new($false) }
$script:fixtureZip = $Zip
$prior = Read-PortableManifest $root
if ((Install-PortableUpdate $candidate $prior $root) -ne 0) { throw 'Portable install failed.' }
$current = Read-PortableManifest $root
foreach ($name in $release.Files.Keys) {
    if ((Get-FileHash -LiteralPath (Get-PortablePath $root $name)).Hash -ne $release.Files[$name]) { throw "Installed bytes differ: $name" }
}
foreach ($cache in 'cuda','d3dlayers') {
    if ([IO.File]::ReadAllText((Join-Path $root "$cache\sentinel")) -ne $cache) { throw "Lost $cache" }
}
if ($current.Version -ne $version.ToString()) { throw 'Incorrect installed version.' }
if (Get-ChildItem -LiteralPath $root -Force -Filter '.appsandbox-*') { throw 'Portable update left unexpected transaction or staging data.' }
Write-Host "Portable update applied and verified $($release.Files.Count) release files; GPU cache sentinels survived."
