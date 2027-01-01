param([string]$FixtureParent)
if ([Environment]::OSVersion.Platform -ne 'Win32NT') { return }
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\portable-paths.ps1')
. (Join-Path $PSScriptRoot '..\portable-transaction.ps1')

function Write-Fixture($Path, $Contents) {
    $hashes = @{}
    foreach ($name in $Contents.Keys) {
        $file = Join-Path $Path $name
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($file))
        [IO.File]::WriteAllText($file, $Contents[$name])
        $hashes[$name] = (Get-FileHash -LiteralPath $file).Hash
    }
    return $hashes
}

function Assert-Snapshot($Path, $Expected) {
    $files = @(Get-ChildItem -LiteralPath $Path -File -Force -Recurse)
    if ($files.Count -ne $Expected.Count) { throw "Unexpected file count at $Path." }
    foreach ($file in $files) {
        $key = $file.FullName.Substring($Path.Length + 1).Replace('\','/')
        if ((Get-FileHash -LiteralPath $file.FullName).Hash -ne $Expected[$key]) { throw "Unexpected contents: $key" }
    }
}

$previous = @{'AppSandbox.exe'='A'; 'portable-release.json'='Release A'; 'resources/zz.dll'='old'; 'web/retired.js'='retired'}
$incoming = @{'AppSandbox.exe'='B'; 'portable-release.json'='Release B'; 'resources/zz.dll'='new'; 'web/added.js'='added'}
$locals = @{'cuda/local.dat'='gpu'; 'd3dlayers/cache.dll'='d3d'; 'resources/local.ini'='custom'; 'notes.txt'='notes'}
foreach ($mode in 'normal','collision','modified','deny-rename','deny-read') {
    $root = Join-Path $FixtureParent "$mode\live"
    $stage = Join-Path $FixtureParent "$mode\stage"
    $old = Write-Fixture $root $previous
    $new = Write-Fixture $stage $incoming
    $local = Write-Fixture $root $locals
    $before = $old + $local
    if ($mode -eq 'collision') { $before += Write-Fixture $root @{'web/added.js'='user file'} }
    if ($mode -eq 'modified') {
        $changed = Write-Fixture $root @{'resources/zz.dll'='local change'}
        $before['resources/zz.dll'] = $changed['resources/zz.dll']
    }
    $lock = $null
    $rejected = $false
    if ($mode -like 'deny-*') {
        $share = if ($mode -eq 'deny-rename') { [IO.FileShare]::Read } else { [IO.FileShare]::None }
        $lock = [IO.File]::Open((Join-Path $root 'resources/zz.dll'), 'Open', 'Read', $share)
    }
    try {
        try { Invoke-PortableTransaction $root $stage $old $new }
        catch { if ($mode -eq 'normal') { throw }; $rejected = $true }
    } finally { if ($lock) { $lock.Dispose() } }
    if ($mode -ne 'normal' -and !$rejected) { throw "Expected rejection: $mode" }
    Repair-PortableTransaction $root
    Repair-PortableTransaction $root
    $expected = if ($mode -eq 'normal') { $new + $local } else { $before }
    Assert-Snapshot $root $expected
}

foreach ($committed in $false,$true) {
    $root = Join-Path $FixtureParent "interrupted-$committed\live"
    $stage = Join-Path $FixtureParent "interrupted-$committed\stage"
    $old = Write-Fixture $root @{'AppSandbox.exe'='old host'; 'web/app.js'='old web'}
    $new = Write-Fixture $stage @{'AppSandbox.exe'='new host'; 'web/app.js'='new web'}
    $ops = @(Get-PortableOperations $root $stage $old $new)
    $dir = [IO.Directory]::CreateDirectory((Join-Path $root '.appsandbox-transaction')).FullName
    [IO.File]::WriteAllText((Join-Path $dir 'plan.json'), (@{Format=1;Operations=$ops} | ConvertTo-Json -Depth 4))
    foreach ($op in $ops) {
        [IO.File]::Move((Join-Path $root $op.Path), (Join-Path $dir "$($op.Index).bak"))
        if ($committed -or $op.Path -ne 'AppSandbox.exe') {
            [IO.File]::Move((Join-Path $stage $op.Path), (Join-Path $root $op.Path))
        }
    }
    if ($committed) {
        [IO.File]::WriteAllText((Join-Path $dir 'committed'), '1')
        $target = Join-Path $root 'web\app.js'
        [IO.File]::WriteAllText($target, 'damaged after commit')
        $refused = $false
        try { Repair-PortableTransaction $root } catch { $refused = $_.Exception.Message -like '*backups retained*' }
        if (!$refused -or @(Get-ChildItem -LiteralPath $dir -Filter '*.bak').Count -ne $ops.Count) {
            throw 'A damaged commit was accepted or its recovery backups were lost.'
        }
        [IO.File]::WriteAllText($target, 'new web')
    }
    Repair-PortableTransaction $root
    Repair-PortableTransaction $root
    $expected = if ($committed) { $new } else { $old }
    Assert-Snapshot $root $expected
}
Write-Host 'Portable migration, local-file preservation, lock rollback, and interrupted transaction recovery passed.'
