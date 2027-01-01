[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Stage,
    [Parameter(Mandatory)][string]$OutputDirectory,
    [Parameter(Mandatory)][ValidateSet('x64','ARM64')][string]$Platform,
    [Parameter(Mandatory)][ValidatePattern('^\d+\.\d+\.\d+$')][string]$Version,
    [string]$WixPath = $env:ASB_WIX,
    [string]$LauncherPath
)
$ErrorActionPreference = 'Stop'
if ([Environment]::OSVersion.Platform -ne 'Win32NT') { throw 'The Windows installer requires Windows.' }
$Stage = (Get-Item -LiteralPath $Stage).FullName
$OutputDirectory = (Get-Item -LiteralPath $OutputDirectory).FullName
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$arch = $Platform.ToLowerInvariant()

function Assert-ReleaseStage {
    $folders = 'drivers', 'resources', 'web', 'headless-api', 'vm-upgrade'
    $files = @('AppSandbox.exe', 'appsandbox_core.dll', 'WebView2Loader.dll', 'iso-patch.exe')
    if ($arch -eq 'x64') { $files += 'appsandbox-cuda-updater.exe' }
    $allowed = $files + $folders
    foreach ($item in Get-ChildItem -Force -LiteralPath $Stage) {
        if ($item.Name -notin $allowed) { throw "Unexpected release root entry: $($item.Name)" }
    }
    foreach ($dir in $folders) {
        if (!(Test-Path -LiteralPath (Join-Path $Stage $dir) -PathType Container)) { throw "Missing directory: $dir" }
    }
    foreach ($file in $files + @("vm-upgrade\VM-Upgrade-$Version-win-$arch.zip", 'resources\THIRD-PARTY-NOTICES.txt', 'headless-api\asb.py', 'drivers\devcon.exe')) {
        if (!(Test-Path -LiteralPath (Join-Path $Stage $file) -PathType Leaf)) { throw "Missing release file: $file" }
    }
    $pending = [Collections.Generic.Stack[string]]::new()
    $pending.Push($Stage)
    while ($pending.Count) {
        $dir = Get-Item -LiteralPath $pending.Pop()
        if ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Linked stage path: $($dir.FullName)" }
        foreach ($item in Get-ChildItem -LiteralPath $dir.FullName -Force) {
            if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Linked stage path: $($item.FullName)" }
            if ($item.PSIsContainer) { $pending.Push($item.FullName) }
        }
    }
    $hostExe = Get-Item -LiteralPath (Join-Path $Stage 'AppSandbox.exe')
    $info = $hostExe.VersionInfo
    if ($info.Comments -cne 'AppSandbox host maintenance protocol 1') {
        throw 'Rebuild AppSandbox.exe from the installer branch to include the maintenance guard.'
    }
    if ("$($info.FileMajorPart).$($info.FileMinorPart).$($info.FileBuildPart)" -ne $Version) {
        throw 'The host file version differs from the requested MSI version.'
    }
    $reader = [IO.BinaryReader]::new($hostExe.OpenRead())
    try {
        if ($reader.ReadUInt16() -ne 0x5a4d) { throw 'Invalid host executable.' }
        $reader.BaseStream.Position = 0x3c
        $reader.BaseStream.Position = $reader.ReadUInt32()
        $machine = if ($arch -eq 'x64') { 0x8664 } else { 0xaa64 }
        if ($reader.ReadUInt32() -ne 0x4550 -or $reader.ReadUInt16() -ne $machine) { throw 'Incorrect host PE architecture.' }
    } finally { $reader.Dispose() }
}

function Invoke-Wix([string[]]$Arguments) {
    if ([IO.Path]::GetExtension($WixPath) -eq '.dll') { & dotnet --roll-forward Major $WixPath @Arguments }
    else { & $WixPath @Arguments }
    if ($LASTEXITCODE -ne 0) { throw "WiX failed (exit $LASTEXITCODE)." }
}

Assert-ReleaseStage
if (!$WixPath) { $WixPath = (Get-Command wix.exe -ErrorAction Stop).Source }
$WixPath = (Get-Item -LiteralPath $WixPath).FullName
$scratchRoot = [IO.Directory]::CreateDirectory((Join-Path $repo 'obj\windows-installer')).FullName
$scratch = [IO.Directory]::CreateDirectory((Join-Path $scratchRoot ([guid]::NewGuid().ToString()))).FullName
$msi = Join-Path $OutputDirectory ("_installer-{0}.msi" -f [guid]::NewGuid())
try {
    $guard = Join-Path $scratch 'Maintenance.exe'
    $csc = Join-Path ([Runtime.InteropServices.RuntimeEnvironment]::GetRuntimeDirectory()) 'csc.exe'
    if (!(Test-Path -LiteralPath $csc)) { $csc = Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319\csc.exe' }
    & $csc /nologo /target:winexe /platform:anycpu "/out:$guard" (Join-Path $PSScriptRoot 'Maintenance.cs')
    if ($LASTEXITCODE -ne 0) { throw 'Failed to build the maintenance guard.' }
    if (!$LauncherPath) {
        & (Join-Path $PSScriptRoot 'build-launcher.ps1') -Directory $scratch -Version $Version
        $LauncherPath = Join-Path $scratch 'AppSandboxLauncher.exe'
    }

    $hash = [Security.Cryptography.SHA256]::Create()
    try { $id = $hash.ComputeHash([Text.Encoding]::UTF8.GetBytes("jamesstringer90/appsandbox/$arch/$Version")) }
    finally { $hash.Dispose() }
    $productCode = [guid]::new([byte[]]$id[0..15]).ToString()
    $name = "AppSandbox-$Version-win-$arch.msi"
    Invoke-Wix @('build', (Join-Path $PSScriptRoot 'Package.wxs'), '-arch', $arch,
        '-bindpath', "payload=$Stage", '-d', "Source=$PSScriptRoot", '-d', "Guard=$guard", '-d', "Launcher=$LauncherPath",
        '-d', "Version=$Version", '-d', "Platform=$arch", '-d', "ProductCode=$productCode",
        '-intermediateFolder', $scratch, '-pdbtype', 'none', '-o', $msi)
    $destination = Join-Path $OutputDirectory $name
    if ([IO.File]::Exists($destination)) { [IO.File]::Replace($msi, $destination, [Management.Automation.Language.NullString]::Value) }
    else { [IO.File]::Move($msi, $destination) }
    Write-Host "Windows installer: $destination"
} finally {
    if ([IO.File]::Exists($msi)) { [IO.File]::Delete($msi) }
    if ((Split-Path -Parent $scratch) -eq $scratchRoot) { Remove-Item -LiteralPath $scratch -Recurse -Force }
}
