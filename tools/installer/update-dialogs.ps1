Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

function New-UpdateForm([string]$Title, [int]$Width, [int]$Height) {
    $form = [Windows.Forms.Form]::new()
    $form.Text = $Title
    $form.StartPosition = 'CenterScreen'
    $form.AutoScaleMode = 'Font'
    $form.Font = [Drawing.SystemFonts]::MessageBoxFont
    $form.ClientSize = [Drawing.Size]::new($Width, $Height)
    $form.MinimumSize = $form.Size
    return $form
}

function Add-UpdateControl($Form, $Control, [string]$Text, [int]$X, [int]$Y, [int]$Width, [int]$Height) {
    $Control.Text = $Text
    $Control.SetBounds($X, $Y, $Width, $Height)
    $Form.Controls.Add($Control)
}

function New-PreferencesForm($Prefs) {
    $form = New-UpdateForm 'AppSandbox update settings' 385 165
    try {
        $form.FormBorderStyle = 'FixedDialog'
        $form.MaximizeBox = $false
        $enabled = [Windows.Forms.CheckBox]::new()
        Add-UpdateControl $form $enabled 'Enable update checks' 18 14 320 26
        $enabled.Checked = $prefs.Enabled
        Add-UpdateControl $form ([Windows.Forms.Label]::new()) 'Check every' 18 57 78 24
        $interval = [Windows.Forms.NumericUpDown]::new()
        $interval.AccessibleName = 'Check interval'
        Add-UpdateControl $form $interval '' 102 52 78 28
        $interval.Minimum = 1
        $interval.Maximum = 43200
        $units = [Windows.Forms.ComboBox]::new()
        $units.AccessibleName = 'Interval units'
        Add-UpdateControl $form $units '' 192 52 140 28
        $units.DropDownStyle = 'DropDownList'
        $units.Items.AddRange(@('minutes', 'hours', 'days'))
        $scales = @(1, 60, 1440)
        $index = if ($prefs.IntervalMinutes % 1440 -eq 0) { 2 } elseif ($prefs.IntervalMinutes % 60 -eq 0) { 1 } else { 0 }
        $units.Add_SelectedIndexChanged({ $interval.Maximum = 43200 / $scales[$units.SelectedIndex] }.GetNewClosure())
        $units.SelectedIndex = $index
        $interval.Value = $prefs.IntervalMinutes / $scales[$index]
        $interval.Enabled = $units.Enabled = $enabled.Checked
        $enabled.Add_CheckedChanged({ $interval.Enabled = $units.Enabled = $enabled.Checked }.GetNewClosure())
        $save = [Windows.Forms.Button]::new()
        Add-UpdateControl $form $save 'Save' 173 110 90 32
        $save.DialogResult = 'OK'
        $cancel = [Windows.Forms.Button]::new()
        Add-UpdateControl $form $cancel 'Cancel' 276 110 90 32
        $cancel.DialogResult = 'Cancel'
        $form.AcceptButton = $save
        $form.CancelButton = $cancel
        $form.Tag = @{ Enabled = $enabled; Interval = $interval; Units = $units; Scales = $scales }
        return $form
    } catch { $form.Dispose(); throw }
}

function Show-UpdatePreferences {
    $form = New-PreferencesForm (Get-UpdatePreferences)
    try {
        if ($form.ShowDialog() -eq 'OK') {
            $controls = $form.Tag
            Set-UpdatePreference 'IntervalMinutes' ([int]($controls.Interval.Value * $controls.Scales[$controls.Units.SelectedIndex])) 'DWord'
            Set-UpdatePreference 'Enabled' ([int]$controls.Enabled.Checked) 'DWord'
        }
    } finally { $form.Dispose() }
}

function Show-PortableMenu {
    $form = New-UpdateForm 'AppSandbox portable' 280 164
    try {
        $form.MaximizeBox = $false
        $form.FormBorderStyle = 'FixedDialog'
        $position = 12
        foreach ($item in @(
            @{ Caption = 'Open AppSandbox'; Action = 'Yes' },
            @{ Caption = 'Check for updates'; Action = 'OK' },
            @{ Caption = 'Update settings'; Action = 'Retry' }
        )) {
            $button = [Windows.Forms.Button]::new()
            Add-UpdateControl $form $button $item.Caption 16 $position 248 38
            $button.DialogResult = $item.Action
            $position += 48
        }
        return $form.ShowDialog()
    } finally { $form.Dispose() }
}

function New-ReleaseForm($Candidate, [string]$InstalledVersion, [switch]$Running) {
    $form = New-UpdateForm 'AppSandbox update available' 610 420
    try {
        $heading = "AppSandbox $($Candidate.Version) is available. Installed version: $InstalledVersion"
        Add-UpdateControl $form ([Windows.Forms.Label]::new()) $heading 16 15 575 24
        $notes = [Windows.Forms.TextBox]::new()
        $notes.Multiline = $true
        $notes.ReadOnly = $true
        $notes.ScrollBars = 'Vertical'
        $notes.AccessibleName = 'Release notes'
        $body = if ([string]::IsNullOrWhiteSpace($Candidate.Notes)) { 'The maintainer did not include release notes.' } else { $Candidate.Notes -replace '\r?\n', [Environment]::NewLine }
        Add-UpdateControl $form $notes $body 16 47 578 257
        $notes.Anchor = 'Top, Bottom, Left, Right'
        $hint = if (!$Candidate.PackageAvailable) { 'The Windows package for this installation has not been published yet.' }
            elseif ($Running) { 'The update will run after you exit AppSandbox and its VMs.' }
            elseif ($Candidate.Kind -eq 'zip') { 'The update will be applied to your portable folder.' }
            else { 'Updating requires Windows administrator approval.' }
        $label = [Windows.Forms.Label]::new()
        Add-UpdateControl $form $label $hint 16 320 578 24
        $label.Anchor = 'Bottom, Left'
        $delay = [Windows.Forms.ComboBox]::new()
        Add-UpdateControl $form $delay '' 16 365 130 28
        $delay.Anchor = 'Bottom, Left'
        $delay.DropDownStyle = 'DropDownList'
        $delay.AccessibleName = 'Deferral duration'
        $delay.Items.AddRange(@('1 hour', '1 day', '7 days'))
        $delay.SelectedIndex = 1
        $later = [Windows.Forms.Button]::new()
        Add-UpdateControl $form $later 'Defer' 155 360 92 32
        $later.Anchor = 'Bottom, Left'
        $later.DialogResult = 'Cancel'
        $update = [Windows.Forms.Button]::new()
        $caption = if ($Running) { 'Update after exit' } else { 'Update now' }
        Add-UpdateControl $form $update $caption 428 360 166 32
        $update.Anchor = 'Bottom, Right'
        $update.DialogResult = 'OK'
        $update.Enabled = $Candidate.PackageAvailable
        $link = [Windows.Forms.LinkLabel]::new()
        Add-UpdateControl $form $link 'View release on GitHub' 264 368 153 23
        $link.Anchor = 'Bottom, Left'
        $link.Add_LinkClicked({ Start-Process $Candidate.ReleaseUrl }.GetNewClosure())
        $form.CancelButton = $later
        $form.Tag = $delay
        return $form
    } catch { $form.Dispose(); throw }
}

function Show-ReleaseDialog($Candidate, [string]$InstalledVersion, [switch]$Running) {
    $form = New-ReleaseForm $Candidate $InstalledVersion -Running:$Running
    try {
        $accepted = $form.ShowDialog() -eq 'OK'
        return [pscustomobject]@{ Update = $accepted; DeferHours = @(1,24,168)[$form.Tag.SelectedIndex] }
    } finally { $form.Dispose() }
}
