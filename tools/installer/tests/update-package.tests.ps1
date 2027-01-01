[CmdletBinding()]
param([string]$Msi, [version]$Version, [ValidateSet('x64','arm64')][string]$Platform)
if ([Environment]::OSVersion.Platform -ne 'Win32NT') { return }
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\update-package.ps1')
$Msi = (Get-Item -LiteralPath $Msi).FullName
$digest = (Get-FileHash -LiteralPath $Msi).Hash
$asset = [pscustomobject]@{
    name = "AppSandbox-$Version-win-$Platform.msi"; state = 'uploaded'
    digest = "sha256:$digest"; size = (Get-Item -LiteralPath $Msi).Length
    browser_download_url = "https://github.com/jamesstringer90/appsandbox/releases/download/v$Version/AppSandbox-$Version-win-$Platform.msi"
}
$release = [pscustomobject]@{ tag_name = "v$Version"; draft = $false; prerelease = $false; assets = @($asset); body = 'Upstream release notes.' }

function Expect-Rejection([scriptblock]$Case, [string]$Reason) {
    try { & $Case }
    catch { if ($_.Exception.Message -like "*$Reason*") { return }; throw }
    throw "Expected rejection containing '$Reason'."
}

$old = [version]'0.0.0'
$candidate = Get-UpdateCandidate $release $old $Platform
if (!$candidate.PackageAvailable -or $candidate.Hash -ne $digest -or $candidate.Notes -ne $release.body) { throw 'Missing matching update or notes.' }
$portableAsset = [pscustomobject]@{name=$asset.name.Replace('.msi','.zip'); state='uploaded'; digest=('sha256:' + 'a' * 64)
    size=123; browser_download_url=$asset.browser_download_url.Replace('.msi','.zip')}
$release.assets = @($portableAsset, $asset)
$portableCandidate = Get-UpdateCandidate $release $old $Platform 'zip'
if (!$portableCandidate.PackageAvailable -or $portableCandidate.Url -cne $portableAsset.browser_download_url -or
    $portableCandidate.Hash -ne ('a' * 64) -or $portableCandidate.Notes -ne $release.body -or
    (Get-UpdateCandidate $release $old $Platform 'msi').Url -ne $candidate.Url) { throw 'Release asset selection crossed install types.' }
$release.assets = @($asset)
if ((Get-UpdateCandidate $release $old $Platform 'zip').PackageAvailable) { throw 'A portable installation selected an MSI.' }
if (Get-UpdateCandidate $release $Version $Platform) { throw 'Same-version update offered.' }
if (Get-UpdateCandidate $release ([version]'255.255.65535') $Platform) { throw 'Downgrade offered.' }
$opposite = if ($Platform -eq 'x64') { 'arm64' } else { 'x64' }
$pending = Get-UpdateCandidate $release $old $opposite
if ($pending.PackageAvailable -or $pending.Url -or $pending.Notes -ne $release.body) { throw 'Pending release lost its notes or selected the wrong asset.' }
foreach ($flag in 'draft', 'prerelease') {
    $release.$flag = $true
    if (Get-UpdateCandidate $release $old $Platform) { throw "$flag release accepted." }
    $release.$flag = $false
}
$release.assets = @($asset, $asset)
Expect-Rejection { Get-UpdateCandidate $release $old $Platform } 'inconsistent'
$release.assets = @($asset)
$asset.browser_download_url = $asset.browser_download_url.Replace('jamesstringer90', 'another-owner')
Expect-Rejection { Get-UpdateCandidate $release $old $Platform } 'inconsistent'
$asset.browser_download_url = $candidate.Url
$asset.digest = 'sha256:'
Expect-Rejection { Get-UpdateCandidate $release $old $Platform } 'inconsistent'

$config = [pscustomobject]@{ Platform = $Platform }
Assert-UpdateIdentity $Msi $candidate $config
$config.Platform = $opposite
Expect-Rejection { Assert-UpdateIdentity $Msi $candidate $config } 'architecture'
$config.Platform = $Platform
$candidate.Version = [version]'255.255.65535'
Expect-Rejection { Assert-UpdateIdentity $Msi $candidate $config } 'ProductVersion'
$candidate.Hash = '0' * 64
Expect-Rejection { Assert-UpdateIdentity $Msi $candidate $config } 'digest'
Write-Host "Release selection, MSI identity, and integrity checks passed for $Platform."
