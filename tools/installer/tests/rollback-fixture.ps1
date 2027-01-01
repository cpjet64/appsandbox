if ([Environment]::OSVersion.Platform -ne 'Win32NT') { return }

function Add-FixtureFailure($Source, $Destination) {
    [IO.File]::Copy($Source, $Destination)
    $installer = New-Object -ComObject WindowsInstaller.Installer
    try {
        $db = $installer.OpenDatabase($Destination, 1)
        try {
            foreach ($query in @(
                "INSERT INTO ``CustomAction`` (``Action``, ``Type``, ``Target``) VALUES ('FailLifecycleFixture', 19, 'Intentional rollback test')",
                "INSERT INTO ``InstallExecuteSequence`` (``Action``, ``Sequence``) VALUES ('FailLifecycleFixture', 6510)"
            )) {
                $view = $db.OpenView($query)
                try { $view.Execute() }
                finally { $view.Close(); [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($view) }
            }
            $db.Commit()
        } finally { [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($db) }
    } finally { [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($installer) }
}
