function Expand-PortableRelease([string]$Zip, [string]$Stage, $Candidate, $Config) {
    if ((Get-FileHash -LiteralPath $Zip).Hash -ne $Candidate.Hash) { throw 'Portable ZIP digest mismatch.' }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive = [IO.Compression.ZipFile]::OpenRead($Zip)
    $seen = @{}
    try {
        if (!$archive.GetEntry('portable-release.json')) { throw 'This ZIP predates portable update support.' }
        $bytes = 0L
        foreach ($entry in $archive.Entries) {
            $name = $entry.FullName.Replace('\','/')
            if ($name.EndsWith('/')) {
                [void](Get-PortablePath $Stage ($name + 'directory-check'))
                continue
            }
            $target = Get-PortablePath $Stage $name
            if ($seen.ContainsKey($name)) { throw "Duplicate ZIP entry: $name" }
            $seen[$name] = $true
            $bytes += $entry.Length
            if ($bytes -gt 4GB) { throw 'Portable ZIP expands beyond the package size limit.' }
            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target))
            [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $target)
        }
    } finally { $archive.Dispose() }
    $new = Read-PortableManifest $Stage
    if ($new.Version -ne $Candidate.Version.ToString() -or $new.Platform -ne $Config.Platform -or $seen.Count -ne $new.Files.Count) {
        throw 'Portable ZIP identity or contents differ from the release metadata.'
    }
    foreach ($name in $seen.Keys) {
        if (!$new.Files.ContainsKey($name) -or (Get-FileHash -LiteralPath (Get-PortablePath $Stage $name)).Hash -ne $new.Files[$name]) {
            throw "Portable ZIP manifest mismatch: $name"
        }
    }
    $hostFile = Get-Item -LiteralPath (Get-PortablePath $Stage 'AppSandbox.exe')
    $info = $hostFile.VersionInfo
    if ("$($info.FileMajorPart).$($info.FileMinorPart).$($info.FileBuildPart)" -ne $new.Version -or
        $info.Comments -ne 'AppSandbox host maintenance protocol 1') { throw 'Incorrect portable host version or capability.' }
    $reader = [IO.BinaryReader]::new($hostFile.OpenRead())
    try {
        if ($reader.ReadUInt16() -ne 0x5a4d) { throw 'Invalid portable PE header.' }
        $reader.BaseStream.Position = 0x3c
        $reader.BaseStream.Position = $reader.ReadUInt32()
        $machine = if ($new.Platform -eq 'x64') { 0x8664 } else { 0xaa64 }
        if ($reader.ReadUInt32() -ne 0x4550 -or $reader.ReadUInt16() -ne $machine) { throw 'Incorrect portable host architecture.' }
    } finally { $reader.Dispose() }
    return $new
}

function Open-PortableDownloadLease([string]$Root) {
    $path = Join-Path $Root '.appsandbox-download.lock'
    return [IO.FileStream]::new($path, [IO.FileMode]::CreateNew, [IO.FileAccess]::ReadWrite,
        [IO.FileShare]::None, 4096, [IO.FileOptions]::DeleteOnClose)
}

function Clear-PortableDownload([string]$Root) {
    $dir = [IO.Path]::Combine($Root, '.appsandbox-download')
    Assert-OrdinaryPortablePath $dir
    if (![IO.Directory]::Exists($dir)) { return }
    $receipt = Join-Path $dir 'owner.txt'
    Assert-OrdinaryPortablePath $receipt
    if (![IO.File]::Exists($receipt) -or [IO.File]::ReadAllText($receipt) -cne 'AppSandbox portable download v1') {
        throw "An unrecognized directory occupies $dir. Its contents have been preserved."
    }
    $pending = [Collections.Generic.Stack[string]]::new()
    $pending.Push($dir)
    while ($pending.Count) {
        $parent = $pending.Pop()
        foreach ($item in Get-ChildItem -Force -LiteralPath $parent) {
            Assert-OrdinaryPortablePath $item.FullName
            if ($parent -eq $dir -and $item.Name -notin 'owner.txt','stage','release.zip') { throw "Unexpected file in $dir." }
            if ($item.PSIsContainer) { $pending.Push($item.FullName) }
        }
    }
    # Keep the ownership receipt until all substantial staging data is gone.
    $stage = Join-Path $dir 'stage'
    if ([IO.Directory]::Exists($stage)) { [IO.Directory]::Delete($stage, $true) }
    [IO.File]::Delete((Join-Path $dir 'release.zip'))
    $retired = Join-Path $Root ('.appsandbox-complete-' + [guid]::NewGuid())
    [IO.Directory]::Move($dir, $retired)
    [IO.File]::Delete((Join-Path $retired 'owner.txt'))
    [IO.Directory]::Delete($retired)
}

function Recover-PortableDownload([string]$Root) {
    if (![IO.Directory]::Exists((Join-Path $Root '.appsandbox-download'))) { return }
    Assert-PortableUser
    try { $lease = Open-PortableDownloadLease $Root } catch [IO.IOException] { return }
    try { Clear-PortableDownload $Root } finally { $lease.Dispose() }
}

function Install-PortableUpdate($Candidate, $Config, [string]$Root) {
    Assert-PortableUser
    $root = [IO.Path]::GetFullPath($Root)
    $lease = Open-PortableDownloadLease $root
    $scratch = Join-Path $root '.appsandbox-download'
    $owned = $false
    try {
        Clear-PortableDownload $root
        $initial = [IO.Directory]::CreateDirectory((Join-Path $root ('.appsandbox-plan-' + [guid]::NewGuid()))).FullName
        [IO.File]::WriteAllText((Join-Path $initial 'owner.txt'), 'AppSandbox portable download v1')
        [IO.Directory]::Move($initial, $scratch)
        $owned = $true
        $zip = Join-Path $scratch 'release.zip'
        Save-UpdatePackage $Candidate $zip
        $stage = [IO.Directory]::CreateDirectory((Join-Path $scratch 'stage')).FullName
        $new = Expand-PortableRelease $zip $stage $Candidate $Config
        $guard = Enter-PortableMaintenance
        try {
            $old = Read-PortableManifest $root
            if ($old.Version -ne $Config.Version -or [version]$new.Version -le [version]$old.Version) {
                throw 'The portable installation changed. Check again.'
            }
            Invoke-PortableTransaction $root $stage $old.Files $new.Files
        } finally { $guard.Dispose() }
    } finally {
        try { if ($owned) { Clear-PortableDownload $root } } finally { $lease.Dispose() }
    }
    return 0
}
