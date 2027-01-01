$updatePreferencePath = 'HKCU:\Software\AppSandbox\Updates'

function Get-UpdateSchedulePath([string]$Directory) {
    $normalized = [IO.Path]::GetFullPath($Directory).TrimEnd('\').ToUpperInvariant()
    $hash = [Security.Cryptography.SHA256]::Create()
    try { $id = [BitConverter]::ToString($hash.ComputeHash([Text.Encoding]::UTF8.GetBytes($normalized))).Replace('-','') }
    finally { $hash.Dispose() }
    return "$updatePreferencePath\$id"
}
$updateSchedulePath = Get-UpdateSchedulePath $PSScriptRoot

function Get-UpdatePreferences {
    $row = Get-ItemProperty -LiteralPath $updatePreferencePath -ErrorAction SilentlyContinue
    $schedule = Get-ItemProperty -LiteralPath $updateSchedulePath -ErrorAction SilentlyContinue
    $minutes = 0
    [void][int]::TryParse([string]$row.IntervalMinutes, [ref]$minutes)
    if ($minutes -lt 1 -or $minutes -gt 43200) { $minutes = 1440 }
    $lastAttempt = 0L
    $deferUntil = 0L
    [void][long]::TryParse([string]$schedule.LastAttempt, [ref]$lastAttempt)
    [void][long]::TryParse([string]$schedule.DeferUntil, [ref]$deferUntil)
    [pscustomobject]@{
        Enabled = $null -eq $row.Enabled -or $row.Enabled -eq 1
        IntervalMinutes = $minutes
        LastAttempt = $lastAttempt
        DeferVersion = [string]$schedule.DeferVersion
        DeferUntil = $deferUntil
    }
}

function Set-UpdatePreference([string]$Name, $Value, [string]$Type) {
    $path = if ($Name -in 'IntervalMinutes','Enabled') { $updatePreferencePath } else { $updateSchedulePath }
    foreach ($key in @('HKCU:\Software\AppSandbox', $updatePreferencePath, $path) | Select-Object -Unique) {
        if (!(Test-Path -LiteralPath $key)) {
            [void](New-Item -Path $key -ErrorAction SilentlyContinue)
        }
    }
    [void](New-ItemProperty -LiteralPath $path -Name $Name -Value $Value -PropertyType $Type -Force)
}

function Test-UpdateDue($Preferences, [long]$Now, [switch]$Manual) {
    if (!$Preferences.Enabled) { return $false }
    if ($Manual -or $Preferences.LastAttempt -le 0 -or $Preferences.LastAttempt -gt $Now) { return $true }
    return ($Now - $Preferences.LastAttempt) -ge [timespan]::FromMinutes($Preferences.IntervalMinutes).Ticks
}

function Test-UpdateDeferred($Preferences, [version]$Version, [long]$Now) {
    return $Preferences.DeferVersion -eq $Version.ToString() -and $Now -lt $Preferences.DeferUntil
}
