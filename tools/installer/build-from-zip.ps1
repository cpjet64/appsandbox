[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$PortableZip,
    [string]$OutputDirectory,
    [string]$MSBuild,
    [string]$WixPath = $env:ASB_WIX
)
$ErrorActionPreference = 'Stop'
if ([Environment]::OSVersion.Platform -ne 'Win32NT') { throw 'The Windows release build requires Windows.' }
$repo = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..')).Path
$zip = Get-Item -LiteralPath $PortableZip
if ($zip.Name -cnotmatch '^AppSandbox-(\d+\.\d+\.\d+)-win-(x64|arm64)\.zip$') {
    throw 'Expected AppSandbox-<version>-win-<x64 or arm64>.zip from a portable release.'
}
$version = $Matches[1]
$platform = if ($Matches[2] -eq 'arm64') { 'ARM64' } else { 'x64' }
[xml]$props = Get-Content -LiteralPath (Join-Path $repo 'Directory.Build.props') -Raw
$group = $props.Project.PropertyGroup | Where-Object AsbVersionMajor | Select-Object -First 1
if (($group.AsbVersionMajor, $group.AsbVersionMinor, $group.AsbVersionPatch -join '.') -ne $version) {
    throw "The ZIP version $version differs from Directory.Build.props."
}

function Find-HostMSBuild {
    $vswhere = Join-Path ([Environment]::GetFolderPath('ProgramFilesX86')) 'Microsoft Visual Studio\Installer\vswhere.exe'
    $installs = & $vswhere -products '*' -requires Microsoft.Component.MSBuild -property installationPath
    if ($LASTEXITCODE -ne 0) { throw 'Visual Studio discovery failed.' }
    foreach ($install in $installs) {
        $toolset = Join-Path $install "MSBuild\Microsoft\VC\v*\Platforms\$platform\PlatformToolsets\v143"
        if (!(Test-Path -Path $toolset)) { continue }
        foreach ($leaf in 'arm64\MSBuild.exe', 'amd64\MSBuild.exe', 'MSBuild.exe') {
            if ($leaf.StartsWith('arm64') -and $env:PROCESSOR_ARCHITECTURE -ne 'ARM64') { continue }
            $path = Join-Path $install "MSBuild\Current\Bin\$leaf"
            if (Test-Path -LiteralPath $path) { return $path }
        }
    }
    throw "MSBuild with the v143 $platform toolset is required."
}

function Build-HostProject([string]$Project) {
    # Build only the host and core. The ZIP supplies the guest payload and drivers.
    $out = (Join-Path $scratch 'native').Replace('\','/') + '/'
    $intermediate = (Join-Path $scratch $Project).Replace('\','/') + '/'
    $solution = $repo.Replace('\','/') + '/'
    & $MSBuild (Join-Path $repo "$Project.vcxproj") /t:Build /nr:false /nologo /v:minimal "/p:Platform=$platform" /p:Configuration=Release "/p:SolutionDir=$solution" "/p:IntDir=$intermediate" "/p:OutDir=$out" /p:PostBuildEventUseInBuild=false
    if ($LASTEXITCODE -ne 0) { throw "$Project build failed (exit $LASTEXITCODE)." }
}

if (!$MSBuild) { $MSBuild = Find-HostMSBuild }
if (!$OutputDirectory) { $OutputDirectory = Join-Path $repo 'bin\windows-installer' }
$output = [IO.Directory]::CreateDirectory([IO.Path]::GetFullPath($OutputDirectory)).FullName
$scratchRoot = [IO.Directory]::CreateDirectory((Join-Path $repo 'obj\windows-installer')).FullName
$scratch = [IO.Directory]::CreateDirectory((Join-Path $scratchRoot ([guid]::NewGuid().ToString()))).FullName
try {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $stage = Join-Path $scratch 'payload'
    $archive = [IO.Compression.ZipFile]::OpenRead($zip.FullName)
    try {
        foreach ($entry in $archive.Entries) {
            $name = $entry.FullName.Replace('\','/')
            if ($name -match '(?:^/|:|(?:^|/)\.\.?(?:/|$))') { throw "Invalid ZIP path: $name" }
        }
        [IO.Compression.ZipFileExtensions]::ExtractToDirectory($archive, $stage)
    } finally { $archive.Dispose() }
    if ([IO.File]::Exists((Join-Path $stage 'portable-release.json'))) {
        . (Join-Path $PSScriptRoot 'portable-paths.ps1')
        $prior = Read-PortableManifest $stage
        if ($prior.Version -ne $version -or $prior.Platform -ne $platform) { throw 'Incorrect portable release identity.' }
        foreach ($file in $portableScripts + @('AppSandboxLauncher.exe','portable-release.json')) {
            [IO.File]::Delete((Get-PortablePath $stage $file))
        }
    }
    Build-HostProject 'AppSandboxCore'
    Build-HostProject 'AppSandbox'
    foreach ($file in 'AppSandbox.exe', 'appsandbox_core.dll') {
        Copy-Item -LiteralPath (Join-Path $scratch "native\$file") -Destination (Join-Path $stage $file) -Force
    }
    & (Join-Path $PSScriptRoot 'package-release.ps1') -Stage $stage -OutputDirectory $output -Platform $platform -Version $version -WixPath $WixPath
} finally {
    if ((Split-Path -Parent $scratch) -eq $scratchRoot) { Remove-Item -LiteralPath $scratch -Recurse -Force }
}
