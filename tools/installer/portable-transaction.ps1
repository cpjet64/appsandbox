function Get-PortableOperations($Root, $Stage, $Old, $New) {
    $names = @('AppSandbox.exe') + @(($Old.Keys + $New.Keys) | Sort-Object -Unique | Where-Object { $_ -ne 'AppSandbox.exe' })
    $index = 0
    foreach ($name in $names) {
        $live = Get-PortablePath $Root $name
        if ([IO.Directory]::Exists($live)) { throw "File conflicts with a local directory: $name" }
        $before = $null
        if ([IO.File]::Exists($live)) {
            if (!$Old.ContainsKey($name)) { throw "Update conflicts with a local file: $name" }
            $before = (Get-FileHash -LiteralPath $live).Hash
            if ($before -ne $Old[$name]) { throw "Packaged file was modified locally: $name" }
        }
        $after = $New[$name]
        if ($after -and (Get-FileHash -LiteralPath (Get-PortablePath $Stage $name)).Hash -ne $after) {
            throw "Staged file has the wrong digest: $name"
        }
        if ($name -ne 'AppSandbox.exe' -and $before -eq $after) { continue }
        [pscustomobject]@{ Path = $name; Before = $before; After = $after; Index = $index }
        $index++
    }
}

function Repair-PortableTransaction([string]$Root) {
    $dir = [IO.Path]::Combine($Root, '.appsandbox-transaction')
    Assert-OrdinaryPortablePath $dir
    if (![IO.Directory]::Exists($dir)) { return }
    $journal = Join-Path $dir 'plan.json'
    $commit = Join-Path $dir 'committed'
    Assert-OrdinaryPortablePath $journal
    Assert-OrdinaryPortablePath $commit
    $plan = [IO.File]::ReadAllText($journal) | ConvertFrom-Json
    if ($plan.Format -ne 1 -or !$plan.Operations.Count) { throw "Unknown portable recovery data at $dir." }
    $done = [IO.File]::Exists($commit)
    if ($done) {
        foreach ($op in $plan.Operations) {
            $live = Get-PortablePath $Root $op.Path
            if ($op.After) {
                if (![IO.File]::Exists($live) -or (Get-FileHash -LiteralPath $live).Hash -ne $op.After) {
                    throw "Committed file is damaged: $($op.Path). Recovery backups retained."
                }
            } elseif ([IO.File]::Exists($live)) { throw "Unexpected file after commit: $($op.Path). Backups retained." }
        }
    }
    for ($i = $plan.Operations.Count - 1; $i -ge 0; --$i) {
        $op = $plan.Operations[$i]
        if ($op.Index -ne $i -or ($op.Before -and $op.Before -notmatch '^[0-9a-f]{64}$') -or
            ($op.After -and $op.After -notmatch '^[0-9a-f]{64}$')) { throw 'Invalid portable recovery record.' }
        $live = Get-PortablePath $Root $op.Path
        $backup = Join-Path $dir "$i.bak"
        Assert-OrdinaryPortablePath $backup
        if ([IO.File]::Exists($backup)) {
            if ((Get-FileHash -LiteralPath $backup).Hash -ne $op.Before) { throw "Damaged backup: $($op.Path)" }
            if ($done) { [IO.File]::Delete($backup) }
            elseif (![IO.File]::Exists($live)) { [IO.File]::Move($backup, $live) }
            elseif ((Get-FileHash -LiteralPath $live).Hash -eq $op.After) {
                [IO.File]::Replace($backup, $live, [Management.Automation.Language.NullString]::Value)
            } else { throw "Recovery found a local change to $($op.Path). Backup retained." }
        } elseif (!$done -and !$op.Before -and [IO.File]::Exists($live)) {
            if ((Get-FileHash -LiteralPath $live).Hash -ne $op.After) { throw "Recovery found a local change to $($op.Path)." }
            [IO.File]::Delete($live)
        } elseif (!$done -and $op.Before) {
            if (![IO.File]::Exists($live) -or (Get-FileHash -LiteralPath $live).Hash -ne $op.Before) {
                throw "Recovery cannot verify the original file: $($op.Path). Backups retained."
            }
        }
    }
    # Remove the journal by directory rename first; a crash during cleanup
    # cannot turn a committed installation back into an uncommitted one.
    $completed = Join-Path $Root ('.appsandbox-complete-' + [guid]::NewGuid())
    [IO.Directory]::Move($dir, $completed)
    [IO.File]::Delete((Join-Path $completed 'plan.json'))
    [IO.File]::Delete((Join-Path $completed 'committed'))
    [IO.Directory]::Delete($completed)
}

function Invoke-PortableTransaction([string]$Root, [string]$Stage, $Old, $New) {
    Repair-PortableTransaction $Root
    $ops = @(Get-PortableOperations $Root $Stage $Old $New)
    if (!$ops.Count -or $ops[0].Path -ne 'AppSandbox.exe' -or !$ops[0].After) { throw 'Update has no host executable.' }
    $dir = Join-Path $Root '.appsandbox-transaction'
    $pending = [IO.Directory]::CreateDirectory((Join-Path $Root ('.appsandbox-plan-' + [guid]::NewGuid()))).FullName
    $plan = @{ Format = 1; Operations = $ops } | ConvertTo-Json -Depth 4
    try {
        [IO.File]::WriteAllText((Join-Path $pending 'plan.json'), $plan)
        [IO.Directory]::Move($pending, $dir)
    } finally {
        if ([IO.Directory]::Exists($pending)) {
            [IO.File]::Delete((Join-Path $pending 'plan.json'))
            [IO.Directory]::Delete($pending)
        }
    }
    try {
        foreach ($op in $ops) {
            $live = Get-PortablePath $Root $op.Path
            $backup = Join-Path $dir "$($op.Index).bak"
            if ($op.Path -eq 'AppSandbox.exe' -or !$op.After) {
                if ($op.Before) { [IO.File]::Move($live, $backup) }
                continue
            }
            $src = Get-PortablePath $Stage $op.Path
            if ($op.Before) { [IO.File]::Replace($src, $live, $backup) }
            else {
                [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($live))
                [IO.File]::Move($src, $live)
            }
        }
        [IO.File]::Move((Get-PortablePath $Stage 'AppSandbox.exe'), (Get-PortablePath $Root 'AppSandbox.exe'))
        [IO.File]::WriteAllText((Join-Path $dir 'committed'), '1')
    } finally { Repair-PortableTransaction $Root }
}
