if ([Environment]::OSVersion.Platform -ne 'Win32NT') { return }
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\update-preferences.ps1')
. (Join-Path $PSScriptRoot '..\update-schedule.ps1')
$now = [DateTime]::UtcNow.Ticks
$prefs = [pscustomobject]@{ Enabled = $true; IntervalMinutes = 60; LastAttempt = $now; DeferUntil = 0L; DeferVersion = '' }
if (Test-UpdateDue $prefs ($now + [TimeSpan]::FromMinutes(59).Ticks)) { throw 'Timer ran early.' }
if (!(Test-UpdateDue $prefs ($now + [TimeSpan]::FromHours(1).Ticks))) { throw 'Timer missed its deadline.' }
if (!(Test-UpdateDue $prefs ($now - 1))) { throw 'Clock rollback suppressed checks.' }

$calls = [Collections.Generic.List[string]]::new()
$candidate = [pscustomobject]@{ Version = [version]'2.0.0'; Notes = 'Release notes'; PackageAvailable = $true }
function Get-UpdatePreferences { $prefs }
function Set-UpdatePreference($Name, $Value, $Type) { $prefs.$Name = $Value }
function Get-InstalledConfig { [pscustomobject]@{ Version = '1.0.0'; Platform = 'x64' } }
function Read-UpdateCandidate($Config) { $calls.Add('fetch'); return $candidate }
function Show-UpdateMessage($Message) { $calls.Add('message') }
function Test-RunningHost { return $false }
function Show-ReleaseDialog($Release, $InstalledVersion, [switch]$Running) {
    if ($Release.Notes -ne 'Release notes' -or $InstalledVersion -ne '1.0.0') { throw 'Incorrect changelog prompt.' }
    $calls.Add('prompt')
    [pscustomobject]@{ Update = $accept; DeferHours = 24 }
}
function Start-ApprovedUpdate($Release) { $calls.Add('install'); return 0 }

$prefs.Enabled = $false
[void](Invoke-ScheduledCheck)
[void](Invoke-ScheduledCheck -Manual)
if (($calls -join ',') -ne 'message') { throw 'Disabled checks reached the network.' }
$calls.Clear()
$prefs.Enabled = $true
$prefs.LastAttempt = 0L
$accept = $false
[void](Invoke-ScheduledCheck)
if (($calls -join ',') -ne 'fetch,prompt' -or $prefs.DeferUntil -le $now) { throw 'First check did not persist deferral.' }
$calls.Clear()
[void](Invoke-ScheduledCheck)
if ($calls.Count) { throw 'Relaunch ignored the timer.' }
$prefs.LastAttempt = 0L
[void](Invoke-ScheduledCheck)
if (($calls -join ',') -ne 'fetch') { throw 'Deferred release prompted again.' }
$calls.Clear()
$accept = $true
[void](Invoke-ScheduledCheck -Manual)
if (($calls -join ',') -ne 'fetch,prompt,install') { throw 'Manual update did not honor acceptance.' }
$calls.Clear()
$candidate.PackageAvailable = $false
[void](Invoke-ScheduledCheck -Manual)
if (($calls -join ',') -ne 'fetch,prompt') { throw 'A release without an MSI was installed.' }
Write-Host 'Interval, clock rollback, disable, manual check, release notes, defer, and update consent passed.'
