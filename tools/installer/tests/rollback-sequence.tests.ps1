param([string]$Msi, [string]$FixtureParent)
if ([Environment]::OSVersion.Platform -ne 'Win32NT') { return }
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'rollback-fixture.ps1')
$fixture = Join-Path $FixtureParent 'rollback.msi'
Add-FixtureFailure (Get-Item -LiteralPath $Msi).FullName $fixture
$installer = New-Object -ComObject WindowsInstaller.Installer
try {
    $db = $installer.OpenDatabase($fixture, 0)
    try {
        $sequence = @()
        foreach ($name in 'InstallExecute','RemoveExistingProducts','FailLifecycleFixture','FinishMaintenance','InstallFinalize') {
            $view = $db.OpenView("SELECT Sequence FROM InstallExecuteSequence WHERE Action='$name'")
            try {
                $view.Execute()
                $row = $view.Fetch()
                try { $sequence += $row.IntegerData(1) }
                finally { [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($row) }
            } finally { $view.Close(); [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($view) }
        }
        if ($sequence[2] -ne 6510 -or ($sequence -join ',') -ne (($sequence | Sort-Object -Unique) -join ',')) {
            throw "Rollback fixture would fail outside the intended major upgrade sequence ($sequence)."
        }
    } finally { [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($db) }
} finally { [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($installer) }
Write-Host 'Verified the injected MSI failure follows old-product removal and precedes transaction commit.'
