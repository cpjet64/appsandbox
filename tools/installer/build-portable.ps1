param([string]$Stage, [string]$Launcher, [string]$Output, [string]$Version, [string]$Platform)
$ErrorActionPreference = 'Stop'
if ([Environment]::OSVersion.Platform -ne 'Win32NT') { throw 'Portable Windows packaging requires Windows.' }
. (Join-Path $PSScriptRoot 'portable-paths.ps1')
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
$sources = [ordered]@{}
foreach ($file in Get-ChildItem -LiteralPath $Stage -File -Recurse -Force) {
    $relative = $file.FullName.Substring($Stage.Length + 1).Replace('\','/')
    [void](Get-PortablePath $Stage $relative)
    $sources[$relative] = $file.FullName
}
foreach ($script in $portableScripts) { $sources[$script] = Join-Path $PSScriptRoot $script }
$sources['AppSandboxLauncher.exe'] = $Launcher
$archive = [IO.Compression.ZipFile]::Open($Output, 'Create')
try {
    $entries = @(foreach ($path in $sources.Keys) {
        $source = $sources[$path]
        [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $source, $path)
        @{ path = $path; sha256 = (Get-FileHash -LiteralPath $source).Hash.ToLowerInvariant() }
    })
    $manifest = @{ format = 1; version = $Version; platform = $Platform; files = $entries } | ConvertTo-Json -Depth 4
    $writer = [IO.StreamWriter]::new($archive.CreateEntry('portable-release.json').Open(), [Text.UTF8Encoding]::new($false))
    try { $writer.Write($manifest) } finally { $writer.Dispose() }
} finally { $archive.Dispose() }
