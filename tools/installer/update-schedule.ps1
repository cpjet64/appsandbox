function Test-RunningHost {
    try {
        $mutex = [Threading.Mutex]::OpenExisting('Global\AppSandboxCoreHost', [Security.AccessControl.MutexRights]::Synchronize)
        $mutex.Dispose()
        return $true
    } catch [Threading.WaitHandleCannotBeOpenedException] { return $false }
    catch [UnauthorizedAccessException] { return $true }
}

function Start-ApprovedUpdate($Candidate) {
    $script:requestedInstall = $true
    # Keep VMs running until the operator exits the host. Disable cancels the wait.
    while (Test-RunningHost) {
        if (!(Get-UpdatePreferences).Enabled) { return 0 }
        Start-Sleep -Seconds 5
    }
    if (!(Get-UpdatePreferences).Enabled) { return 0 }
    if ($Candidate.Kind -eq 'zip') {
        $config = Get-InstalledConfig
        $fresh = Read-UpdateCandidate $config
        if (!$fresh.PackageAvailable -or $fresh.Version -ne $Candidate.Version -or $fresh.Hash -ne $Candidate.Hash) {
            throw 'The offered portable release changed. Check again.'
        }
        return (Install-PortableUpdate $fresh $config $PSScriptRoot)
    }
    $arguments = '-NoLogo -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy RemoteSigned -File "{0}" -InstallVersion {1} -InstallDigest {2}' -f $entryScript, $Candidate.Version, $Candidate.Hash
    $process = Start-Process (Join-Path $PSHOME 'powershell.exe') -Verb RunAs -ArgumentList $arguments -Wait -PassThru
    try { return $process.ExitCode } finally { $process.Dispose() }
}

function Invoke-ScheduledCheck([switch]$Manual) {
    $preferences = Get-UpdatePreferences
    if (!$preferences.Enabled) {
        if ($Manual) { Show-UpdateMessage 'Checks are off. Open AppSandbox update settings to enable them.' }
        return 0
    }
    if (!(Test-UpdateDue $preferences ([DateTime]::UtcNow.Ticks) -Manual:$Manual)) { return 0 }
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $gate = [Threading.Mutex]::new($false, "Local\AppSandbox-Updates-$sid")
    $held = $false
    try {
        try { $held = $gate.WaitOne(0) } catch [Threading.AbandonedMutexException] { $held = $true }
        if (!$held) {
            if ($Manual) { Show-UpdateMessage 'Another update check or installation is already in progress.' }
            return 0
        }
        $preferences = Get-UpdatePreferences
        $now = [DateTime]::UtcNow.Ticks
        if (!(Test-UpdateDue $preferences $now -Manual:$Manual)) { return 0 }
        Set-UpdatePreference 'LastAttempt' $now 'QWord'
        $config = Get-InstalledConfig
        $candidate = Read-UpdateCandidate $config
        $preferences = Get-UpdatePreferences
        if (!$preferences.Enabled) { return 0 }
        if (!$candidate) {
            if ($Manual) { Show-UpdateMessage 'No newer update is available for this installation.' }
            return 0
        }
        if (!$Manual -and (Test-UpdateDeferred $preferences $candidate.Version ([DateTime]::UtcNow.Ticks))) { return 0 }
        $decision = Show-ReleaseDialog $candidate $config.Version -Running:(Test-RunningHost)
        if ($decision.Update -and $candidate.PackageAvailable) { return (Start-ApprovedUpdate $candidate) }
        Set-UpdatePreference 'DeferVersion' $candidate.Version.ToString() 'String'
        Set-UpdatePreference 'DeferUntil' ([DateTime]::UtcNow.AddHours($decision.DeferHours).Ticks) 'QWord'
    } finally {
        if ($held) { $gate.ReleaseMutex() }
        $gate.Dispose()
    }
    return 0
}

function Watch-HostUpdates($Process) {
    try {
        while (!$Process.WaitForExit(60000)) {
            $script:requestedInstall = $false
            try { [void](Invoke-ScheduledCheck) }
            catch { if ($requestedInstall) { Show-UpdateMessage $_.Exception.Message 'Warning' } }
        }
    } finally { $Process.Dispose() }
}
