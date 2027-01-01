[CmdletBinding()]
param([string]$PortableZip, [string]$Msi, [string]$AdministrativeImage)
if ([Environment]::OSVersion.Platform -ne 'Win32NT') { return }
$ErrorActionPreference = 'Stop'
if (!$Msi -or !$PortableZip) { throw 'Pass -Msi and -PortableZip from the same Windows release.' }
$repo = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..\..')).Path
$scratchRoot = [IO.Directory]::CreateDirectory((Join-Path $repo 'obj\windows-installer-tests')).FullName
$scratch = [IO.Directory]::CreateDirectory((Join-Path $scratchRoot ([guid]::NewGuid().ToString()))).FullName
try {
    & (Join-Path $PSScriptRoot 'schedule.tests.ps1')
    & (Join-Path $PSScriptRoot 'approval.tests.ps1')
    & (Join-Path $PSScriptRoot 'dialogs.tests.ps1')
    & (Join-Path $PSScriptRoot 'portable-transaction.tests.ps1') -FixtureParent $scratch
    & (Join-Path $PSScriptRoot 'download-recovery.tests.ps1') -FixtureParent $scratch
    & (Join-Path $PSScriptRoot 'rollback-sequence.tests.ps1') -Msi $Msi -FixtureParent $scratch
    & (Join-Path $PSScriptRoot 'release-pair.tests.ps1') -Msi $Msi -Zip $PortableZip -FixtureParent $scratch -AdministrativeImage $AdministrativeImage
    & (Join-Path $PSScriptRoot 'archive.tests.ps1') -Zip $PortableZip -FixtureParent $scratch
    Write-Host 'Windows installer and portable update suite passed.'
} finally {
    if ((Split-Path -Parent $scratch) -eq $scratchRoot) { Remove-Item -LiteralPath $scratch -Recurse -Force }
}
