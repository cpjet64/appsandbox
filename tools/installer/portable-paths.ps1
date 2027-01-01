# The portable updater manages only paths the release packager can emit.
$portableScripts = @('host-update.ps1', 'update-package.ps1', 'update-dialogs.ps1', 'update-schedule.ps1',
    'update-preferences.ps1', 'portable-paths.ps1', 'portable-update.ps1', 'portable-transaction.ps1')
$portableRootFiles = @('AppSandbox.exe', 'appsandbox_core.dll', 'WebView2Loader.dll', 'iso-patch.exe',
    'appsandbox-cuda-updater.exe', 'AppSandboxLauncher.exe', 'portable-release.json') + $portableScripts

function Get-PortablePath([string]$Root, [string]$Relative) {
    if (!$Relative -or $Relative.Contains('\') -or $Relative.Length -gt 240) { throw "Invalid package path: $Relative" }
    $parts = $Relative.Split('/')
    if ($parts.Count -eq 1 -and $Relative -notin $portableRootFiles) { throw "Unmanaged root file: $Relative" }
    if ($parts.Count -gt 1 -and $parts[0] -notin 'drivers','resources','web','headless-api','vm-upgrade') {
        throw "Unmanaged package directory: $Relative"
    }
    $path = [IO.Path]::GetFullPath($Root)
    foreach ($part in $parts) {
        if (!$part -or $part -match '[<>:"|?*\x00-\x1f]|[. ]$|^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\.|$)') {
            throw "Invalid package path: $Relative"
        }
        Assert-OrdinaryPortablePath $path
        $path = [IO.Path]::Combine($path, $part)
    }
    Assert-OrdinaryPortablePath $path
    return $path
}

function Assert-OrdinaryPortablePath([string]$Path) {
    try { $attributes = [IO.File]::GetAttributes($Path) }
    catch [IO.FileNotFoundException] { return }
    catch [IO.DirectoryNotFoundException] { return }
    if ($attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Linked path cannot participate in a portable update: $Path" }
}

function Read-PortableManifest([string]$Root) {
    $path = Get-PortablePath $Root 'portable-release.json'
    $manifest = [IO.File]::ReadAllText($path) | ConvertFrom-Json
    if ($manifest.format -ne 1 -or $manifest.version -notmatch '^\d+\.\d+\.\d+$' -or $manifest.platform -cnotin 'x64','arm64') {
        throw 'Unsupported portable release manifest.'
    }
    $files = @{}
    foreach ($entry in $manifest.files) {
        [void](Get-PortablePath $Root $entry.path)
        if ($files.ContainsKey($entry.path) -or $entry.path -eq 'portable-release.json' -or $entry.sha256 -notmatch '^[0-9a-f]{64}$') {
            throw "Invalid portable manifest entry: $($entry.path)"
        }
        $files[$entry.path] = $entry.sha256
    }
    foreach ($required in @('AppSandbox.exe','appsandbox_core.dll','AppSandboxLauncher.exe') + $portableScripts) {
        if (!$files.ContainsKey($required)) { throw "Portable release is missing $required." }
    }
    $files['portable-release.json'] = (Get-FileHash -LiteralPath $path).Hash
    [pscustomobject]@{ Version = $manifest.version; Platform = $manifest.platform; Files = $files; Kind = 'zip' }
}

function Assert-PortableUser {
    $who = [Security.Principal.WindowsIdentity]::GetCurrent()
    try {
        if ([Security.Principal.WindowsPrincipal]::new($who).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
            throw 'Open AppSandboxLauncher.exe as your normal Windows user to update a portable copy.'
        }
    } finally { $who.Dispose() }
}

function Enter-PortableMaintenance {
    $security = [Security.AccessControl.MutexSecurity]::new()
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User
    foreach ($identity in $sid, [Security.Principal.SecurityIdentifier]::new('S-1-5-18'), [Security.Principal.SecurityIdentifier]::new('S-1-5-32-544')) {
        $security.AddAccessRule([Security.AccessControl.MutexAccessRule]::new($identity, 'FullControl', 'Allow'))
    }
    $created = $false
    $mutex = [Threading.Mutex]::new($false, 'Global\AppSandboxCoreHost', [ref]$created, $security)
    try {
        if (!$created) { throw 'Exit the running AppSandbox GUI or headless host before updating.' }
        if (Test-Path -LiteralPath 'HKLM:\SOFTWARE\AppSandbox\Installer\Maintenance' -ErrorAction Stop) {
            throw 'Wait for Windows Installer maintenance to finish.'
        }
        return $mutex
    } catch { $mutex.Dispose(); throw }
}
