[CmdletBinding(DefaultParameterSetName='Check')]
param(
    [Parameter(ParameterSetName='Launch')][switch]$Launch,
    [Parameter(ParameterSetName='Settings')][switch]$Settings,
    [Parameter(ParameterSetName='PortableMenu')][switch]$PortableMenu,
    [Parameter(Mandatory,ParameterSetName='Monitor')][ValidateRange(1,2147483647)][int]$MonitorHost,
    [Parameter(Mandatory,ParameterSetName='Install')]
    [ValidatePattern('^\d+\.\d+\.\d+$')][string]$InstallVersion,
    [Parameter(Mandatory,ParameterSetName='Install')]
    [ValidatePattern('^[0-9a-fA-F]{64}$')][string]$InstallDigest
)
if ([Environment]::OSVersion.Platform -ne 'Win32NT') { exit 1 }
$env:PSModulePath = [IO.Path]::Combine($PSHOME, 'Modules')
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'update-package.ps1')
$entryScript = $PSCommandPath
. (Join-Path $PSScriptRoot 'update-dialogs.ps1')
. (Join-Path $PSScriptRoot 'update-preferences.ps1')
. (Join-Path $PSScriptRoot 'update-schedule.ps1')
$portable = [IO.File]::Exists((Join-Path $PSScriptRoot 'portable-release.json')) -or
    [IO.Directory]::Exists((Join-Path $PSScriptRoot '.appsandbox-transaction'))
if ($portable) {
    . (Join-Path $PSScriptRoot 'portable-paths.ps1')
    . (Join-Path $PSScriptRoot 'portable-transaction.ps1')
    . (Join-Path $PSScriptRoot 'portable-update.ps1')
}

function Show-UpdateMessage([string]$Message, [string]$Icon = 'Information') {
    [void][Windows.Forms.MessageBox]::Show($Message, 'AppSandbox updates', 'OK', $Icon)
}

function Install-HostUpdate($Candidate, $Config) {
    # Only the elevated step creates or executes the MSI. Keep it beside the
    # installed, administrator-owned launcher, outside user-writable temp paths.
    $path = Join-Path $PSScriptRoot ("update-{0}.msi" -f [guid]::NewGuid())
    try {
        Save-UpdatePackage $Candidate $path
        $lock = [IO.File]::Open($path, 'Open', 'Read', 'Read')
        try {
            Assert-UpdateIdentity $path $Candidate $Config
            $msiexec = Join-Path ([Environment]::SystemDirectory) 'msiexec.exe'
            $process = Start-Process $msiexec -ArgumentList ('/i "{0}" /passive /norestart' -f $path) -Wait -PassThru
            if ($process.ExitCode -eq 3010) {
                Show-UpdateMessage 'Windows requires a restart to finish the AppSandbox update.'
                return 3010
            }
            if ($process.ExitCode -ne 0) { throw "Windows Installer exited with code $($process.ExitCode)." }
        } finally { $lock.Dispose() }
    } finally {
        if ([IO.File]::Exists($path)) { [IO.File]::Delete($path) }
    }
    return 0
}

function Get-InstalledConfig {
    if ($portable) { return (Read-PortableManifest $PSScriptRoot) }
    $config = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\AppSandbox\Installer'
    if ($config.Directory.TrimEnd('\') -ne $PSScriptRoot.TrimEnd('\')) { throw 'This folder is missing its portable release manifest.' }
    [pscustomobject]@{ Version = $config.Version; Platform = $config.Platform; Kind = 'msi' }
}

function Read-UpdateCandidate($Config) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    try {
        $release = Invoke-RestMethod -UseBasicParsing -TimeoutSec 5 -UserAgent AppSandbox-Host-Updater -Uri 'https://api.github.com/repos/jamesstringer90/appsandbox/releases/latest'
    } catch {
        if ($_.Exception.Response.StatusCode -ne 404) { throw }
        return
    }
    Get-UpdateCandidate $release ([version]$Config.Version) $Config.Platform $Config.Kind
}

$requestedInstall = $false
$result = 0
try {
    if ($portable) { Recover-PortableDownload $PSScriptRoot }
    if ($portable -and [IO.Directory]::Exists((Join-Path $PSScriptRoot '.appsandbox-transaction'))) {
        Assert-PortableUser
        $guard = Enter-PortableMaintenance
        try { Repair-PortableTransaction $PSScriptRoot } finally { $guard.Dispose() }
    }
    if ($PortableMenu) {
        switch (Show-PortableMenu) {
            'Yes' { $Launch = $true }
            'OK' {}
            'Retry' { $Settings = $true }
            default { exit 0 }
        }
    }
    if ($Settings) { Show-UpdatePreferences; exit 0 }
    if ($InstallVersion) {
        if ($portable) { throw 'Portable updates run as the desktop user.' }
        $config = Get-InstalledConfig
        $candidate = Read-UpdateCandidate $config
        if (!$candidate.PackageAvailable -or "$($candidate.Version)" -cne $InstallVersion -or $candidate.Hash -ne $InstallDigest) {
            throw 'The offered update changed. Check for updates again.'
        }
        exit (Install-HostUpdate $candidate $config)
    }
    $result = Invoke-ScheduledCheck -Manual:(!$Launch -and !$MonitorHost)
} catch {
    # Offline startup remains usable. An explicit check or install reports the failure.
    if ((!$Launch -and !$MonitorHost) -or $requestedInstall) { Show-UpdateMessage $_.Exception.Message 'Warning' }
    if ($portable -and [IO.Directory]::Exists((Join-Path $PSScriptRoot '.appsandbox-transaction'))) {
        Show-UpdateMessage "Portable recovery must finish before opening the app. $($_.Exception.Message)" 'Warning'
        exit 1
    }
    $result = 1
}
if ($MonitorHost) {
    while (Get-Process -Id $MonitorHost -ErrorAction SilentlyContinue | Where-Object ProcessName -eq 'AppSandbox') {
        Start-Sleep -Seconds 60
        if (!(Get-Process -Id $MonitorHost -ErrorAction SilentlyContinue)) { break }
        try { [void](Invoke-ScheduledCheck) } catch { if ($requestedInstall) { Show-UpdateMessage $_.Exception.Message 'Warning' } }
    }
}
if ($Launch -and $result -ne 3010) {
    try {
        $process = Start-Process (Join-Path $PSScriptRoot 'AppSandbox.exe') -ArgumentList '--updates-managed' -WorkingDirectory $PSScriptRoot -PassThru
        Watch-HostUpdates $process
    }
    catch { Show-UpdateMessage $_.Exception.Message 'Warning'; exit 1 }
}
exit $result
