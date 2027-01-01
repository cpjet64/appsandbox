[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Stage,
    [Parameter(Mandatory)][string]$OutputDirectory,
    [Parameter(Mandatory)][ValidateSet('x64','ARM64')][string]$Platform,
    [Parameter(Mandatory)][ValidatePattern('^\d+\.\d+\.\d+$')][string]$Version,
    [ValidatePattern('^[a-zA-Z0-9._-]+$')][string]$OS = 'win',
    [string]$WixPath = $env:ASB_WIX
)
$ErrorActionPreference = 'Stop'
if ([Environment]::OSVersion.Platform -ne 'Win32NT') { throw 'Windows release packaging requires Windows.' }
$root = (Get-Item -LiteralPath $OutputDirectory).FullName
$stagePath = (Get-Item -LiteralPath $Stage).FullName
$arch = $Platform.ToLowerInvariant()
$scratch = [IO.Directory]::CreateDirectory((Join-Path $root ("_release-" + [guid]::NewGuid()))).FullName
$zipName = "AppSandbox-$Version-$OS-$arch.zip"
$msiName = "AppSandbox-$Version-win-$arch.msi"
$published = @()
$publishLock = $null
$cleanup = $true
try {
    & (Join-Path $PSScriptRoot 'build-launcher.ps1') -Directory $scratch -Version $Version
    $launcher = Join-Path $scratch 'AppSandboxLauncher.exe'
    & (Join-Path $PSScriptRoot 'build-installer.ps1') -Stage $stagePath -OutputDirectory $scratch -Platform $Platform -Version $Version -WixPath $WixPath -LauncherPath $launcher
    & (Join-Path $PSScriptRoot 'build-portable.ps1') -Stage $stagePath -Launcher $launcher -Output (Join-Path $scratch $zipName) -Version $Version -Platform $arch

    # Expose the pair only after both builds succeed. Preserve previous outputs
    # if Windows refuses to replace either file (for example an open ZIP).
    $lockPath = Join-Path $root ".appsandbox-$Version-$arch.release.lock"
    $publishLock = [IO.FileStream]::new($lockPath, [IO.FileMode]::CreateNew, [IO.FileAccess]::ReadWrite,
        [IO.FileShare]::None, 4096, [IO.FileOptions]::DeleteOnClose)
    foreach ($name in $zipName, $msiName) {
        $destination = Join-Path $root $name
        $new = Join-Path $scratch $name
        if ([IO.File]::Exists($destination)) {
            [IO.File]::Replace($new, $destination, (Join-Path $scratch "$name.previous"))
        } else { [IO.File]::Move($new, $destination) }
        $published += $name
    }
    Write-Host "Portable ZIP: $(Join-Path $root $zipName)"
    Write-Host "Unsigned MSI: $(Join-Path $root $msiName)"
} catch {
    foreach ($name in $published) {
        $destination = Join-Path $root $name
        $backup = Join-Path $scratch "$name.previous"
        try {
            if ([IO.File]::Exists($backup)) { [IO.File]::Replace($backup, $destination, [Management.Automation.Language.NullString]::Value) }
            else { [IO.File]::Delete($destination) }
        } catch {
            $cleanup = $false
            throw "Could not restore $destination. Previous artifacts retained at $scratch."
        }
    }
    throw
} finally {
    if ($publishLock) { $publishLock.Dispose() }
    if ($cleanup -and (Split-Path -Parent $scratch) -eq $root) { Remove-Item -LiteralPath $scratch -Recurse -Force }
}
