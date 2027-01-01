if ([Environment]::OSVersion.Platform -ne 'Win32NT') { return }
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\update-dialogs.ps1')
$prefs = New-PreferencesForm ([pscustomobject]@{ Enabled = $true; IntervalMinutes = 1440 })
try {
    $controls = $prefs.Tag
    if ($controls.Interval.Value -ne 1 -or $controls.Units.SelectedItem -ne 'days') { throw 'Incorrect interval display.' }
    $controls.Units.SelectedIndex = 0
    if ($controls.Interval.Maximum -ne 43200) { throw 'Minute interval selection failed.' }
    $controls.Enabled.Checked = $false
    if ($controls.Interval.Enabled -or $controls.Units.Enabled) { throw 'Disabled interval controls stayed active.' }
} finally { $prefs.Dispose() }

$candidate = [pscustomobject]@{
    Version = '2.0.0'; Notes = 'Example release notes'; PackageAvailable = $false
    ReleaseUrl = 'https://github.com/jamesstringer90/appsandbox/releases/tag/v2.0.0'
}
foreach ($available in $false, $true) {
    $candidate.PackageAvailable = $available
    $form = New-ReleaseForm $candidate '1.0.0' -Running:$available
    try {
        $notes = @($form.Controls | Where-Object AccessibleName -eq 'Release notes')
        if ($notes.Count -ne 1 -or $notes[0].Text -ne $candidate.Notes -or !$notes[0].ReadOnly) { throw 'Release notes not displayed.' }
        $button = $form.Controls | Where-Object DialogResult -eq 'OK'
        if ($button.Enabled -ne $available -or $form.CancelButton.Text -ne 'Defer') { throw 'Incorrect update/defer actions.' }
        if ($available -and $button.Text -ne 'Update after exit') { throw 'Busy host action was unclear.' }
    } finally { $form.Dispose() }
}
Write-Host 'Settings and release-note dialogs passed offscreen control checks.'
