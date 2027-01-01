param([string]$Root, [version]$Version, [string]$Platform, [ValidateSet('msi','zip')][string]$Kind)
if ([Environment]::OSVersion.Platform -ne 'Win32NT') { return }
$ErrorActionPreference = 'Stop'
$registry = @{}
$trace = [Collections.Generic.List[string]]::new()
$originalModules = $env:PSModulePath

# Intercept registry and desktop I/O, while loading and running the scripts
# from the packaged directory. An immediate clock tick exercises the running loop.
function Get-ItemProperty($LiteralPath, $ErrorAction) {
    if ($Kind -eq 'msi' -and $LiteralPath -eq 'HKLM:\SOFTWARE\AppSandbox\Installer') {
        return @{Directory=$Root; Version=$Version.ToString(); Platform=$Platform}
    }
    if ($LiteralPath -notlike 'HKCU:\Software\AppSandbox\Updates*') { throw "Unexpected registry read: $LiteralPath" }
    return $registry[$LiteralPath]
}
function Test-Path($LiteralPath) {
    if ($LiteralPath -like 'HKCU:\Software\AppSandbox*') { return $registry.ContainsKey($LiteralPath) }
    throw "Unexpected registry test: $LiteralPath"
}
function New-Item($Path, $ErrorAction) {
    if ($Path -notlike 'HKCU:\Software\AppSandbox*') { throw "Unexpected registry key: $Path" }
    $registry[$Path] = @{}
}
function New-ItemProperty($LiteralPath, $Name, $Value, $PropertyType, [switch]$Force) {
    $registry[$LiteralPath][$Name] = $Value
}
function Invoke-RestMethod($Uri, [switch]$UseBasicParsing, $TimeoutSec, $UserAgent) {
    $trace.Add("GET $Uri")
    if ($offline) { throw 'Offline fixture' }
    return @{tag_name="v$Version"; draft=$false; prerelease=$false; assets=@()}
}
function Start-Process($FilePath, $ArgumentList, $WorkingDirectory, [switch]$PassThru) {
    $trace.Add("START $FilePath $ArgumentList")
    if ($WorkingDirectory -ne $Root -or !$PassThru) { throw 'Incorrect host launch context.' }
    $process = [pscustomobject]@{ Ticks=0 }
    $process | Add-Member ScriptMethod WaitForExit { param($Milliseconds)
        if ($Milliseconds -ne 60000) { throw 'Unexpected monitor interval.' }
        $this.Ticks++
        return $this.Ticks -gt 1
    }
    $process | Add-Member ScriptMethod Dispose {}
    return $process
}

try {
    . (Join-Path $Root 'update-preferences.ps1')
    $first = $updateSchedulePath
    $second = Get-UpdateSchedulePath (Join-Path $Root 'another copy')
    if ($second -eq $first -or (Get-UpdateSchedulePath $Root.ToUpperInvariant()) -ne $first) {
        throw 'Schedule keys do not identify distinct Windows paths.'
    }
    $updateSchedulePath = $second
    Set-UpdatePreference LastAttempt ([DateTime]::UtcNow.Ticks) QWord
    Set-UpdatePreference DeferVersion '1.0.0' String
    Set-UpdatePreference IntervalMinutes 15 DWord
    $updateSchedulePath = $first
    $prefs = Get-UpdatePreferences
    if ($prefs.LastAttempt -or $prefs.DeferVersion -or $prefs.IntervalMinutes -ne 15) { throw 'One copy suppressed checks for the other.' }
    $get = 'GET https://api.github.com/repos/jamesstringer90/appsandbox/releases/latest'
    $start = "START $(Join-Path $Root 'AppSandbox.exe') --updates-managed"
    foreach ($scenario in 'enabled','disabled','offline') {
        $trace.Clear()
        $offline = $scenario -eq 'offline'
        Set-UpdatePreference Enabled ([int]($scenario -ne 'disabled')) DWord
        Set-UpdatePreference LastAttempt 0L QWord
        & (Join-Path $Root 'host-update.ps1') -Launch
        $expected = if ($scenario -eq 'disabled') { $start } else { "$get,$start" }
        if (($trace -join ',') -ne $expected) { throw "Launch trace failed for $scenario ($trace)." }
    }
    Write-Host "Packaged $Kind startup, offline launch, timer, disabled network access and installation-specific schedules passed."
} finally { $env:PSModulePath = $originalModules }
