if ([Environment]::OSVersion.Platform -ne 'Win32NT') { return }
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\update-schedule.ps1')
$entryScript = Join-Path $PSScriptRoot 'host-update.ps1'
$offer = [pscustomobject]@{Version=[version]'2.0.0'; Hash=('a' * 64); PackageAvailable=$true; Kind='zip'}
$fresh = $offer.PSObject.Copy()
$trace = [Collections.Generic.List[string]]::new()
function Get-UpdatePreferences { @{Enabled=$script:enabled} }
function Test-RunningHost { return $script:running }
function Start-Sleep($Seconds) {
    $trace.Add("wait $Seconds")
    $script:running = $false
    if ($cancel) { $script:enabled = $false }
}
function Get-InstalledConfig { return @{Version='1.0.0';Platform='x64';Kind='zip'} }
function Read-UpdateCandidate($Config) { $trace.Add('recheck'); return $fresh }
function Install-PortableUpdate($Candidate, $Config, $Root) {
    if ($Candidate.Kind -ne 'zip' -or $Candidate.Hash -ne $offer.Hash) { throw 'Unapproved release reached installation.' }
    $trace.Add('install')
    return 0
}
function Start-Process($FilePath, $Verb, $ArgumentList, [switch]$Wait, [switch]$PassThru) {
    if ($FilePath -ne (Join-Path $PSHOME 'powershell.exe') -or $Verb -ne 'RunAs' -or !$Wait -or !$PassThru -or
        !$ArgumentList.Contains(('-File "{0}" -InstallVersion {1} -InstallDigest {2}' -f $entryScript,$offer.Version,$offer.Hash))) {
        throw 'The installed edition did not pass the approved version and digest through elevation.'
    }
    $trace.Add('elevate')
    $proc = [pscustomobject]@{ ExitCode=3010 }
    $proc | Add-Member ScriptMethod Dispose {}
    return $proc
}
foreach ($scenario in 'cancel','changed','unpublished','portable','installed') {
    $script:enabled = $true
    $script:running = $true
    $cancel = $scenario -eq 'cancel'
    $offer.Kind = if ($scenario -eq 'installed') { 'msi' } else { 'zip' }
    $fresh.Hash = if ($scenario -eq 'changed') { 'b' * 64 } else { $offer.Hash }
    $fresh.PackageAvailable = $scenario -ne 'unpublished'
    $trace.Clear()
    $rejected = $false
    try { $code = Start-ApprovedUpdate $offer }
    catch { if ($_.Exception.Message -notlike '*release changed*') { throw }; $rejected = $true }
    $expected = switch ($scenario) {
        'cancel'      { 'wait 5' }
        'changed'     { 'wait 5,recheck' }
        'unpublished' { 'wait 5,recheck' }
        'portable'    { 'wait 5,recheck,install' }
        'installed'   { 'wait 5,elevate' }
    }
    if (($trace -join ',') -ne $expected -or $rejected -ne ($scenario -in 'changed','unpublished') -or
        ($scenario -eq 'installed' -and $code -ne 3010)) { throw "Update consent handling failed for $scenario." }
}
Write-Host 'User consent, wait for host exit, cancellation, release recheck and MSI elevation handoff passed.'
