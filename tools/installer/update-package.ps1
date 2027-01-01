# Shared by the Start menu launcher and the elevated install step.
function Get-UpdateCandidate($Release, [version]$Installed, [string]$Platform, [ValidateSet('zip','msi')][string]$Kind = 'msi') {
    if ($Release.draft -ne $false -or $Release.prerelease -ne $false) { return }
    if ($Platform -cnotin 'x64', 'arm64') { throw 'Unknown installed architecture.' }
    if ($Release.tag_name -cnotmatch '^v(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$') { return }
    $version = [version]$Release.tag_name.Substring(1)
    if ($version -le $Installed) { return }
    $name = "AppSandbox-$version-win-$Platform.$Kind"
    $assets = @($Release.assets | Where-Object { $_.name -ceq $name })
    $repo = 'https://github.com/jamesstringer90/appsandbox'
    $candidate = [pscustomobject]@{
        Version = $version; Notes = [string]$Release.body; ReleaseUrl = "$repo/releases/tag/v$version"
        PackageAvailable = $false; Kind = $Kind; Url = $null; Size = 0L; Hash = $null
    }
    if ($assets.Count -eq 0) { return $candidate }
    $url = "$repo/releases/download/v$version/$name"
    $asset = $assets[0]
    if ($assets.Count -ne 1 -or $asset.state -cne 'uploaded' -or
        $asset.browser_download_url -cne $url -or $asset.digest -notmatch '^sha256:[0-9a-f]{64}$' -or
        [long]$asset.size -le 0 -or [long]$asset.size -gt [int]::MaxValue) {
        throw 'GitHub returned incomplete or inconsistent installer metadata.'
    }
    $candidate.PackageAvailable = $true
    $candidate.Url = $url
    $candidate.Size = [long]$asset.size
    $candidate.Hash = $asset.digest.Substring(7)
    return $candidate
}

function Save-UpdatePackage($Candidate, [string]$Path) {
    $request = [Net.HttpWebRequest]::Create($Candidate.Url)
    $request.UserAgent = 'AppSandbox-Host-Updater'
    $request.Timeout = 30000
    $request.ReadWriteTimeout = 30000
    $response = $request.GetResponse()
    try {
        if ($response.ResponseUri.Scheme -ne 'https') { throw 'Download requires HTTPS.' }
        $inputStream = $response.GetResponseStream()
        $outStream = [IO.File]::Open($Path, 'CreateNew', 'Write', 'None')
        try {
            $buffer = New-Object byte[] 131072
            $deadline = [DateTime]::UtcNow.AddMinutes(15)
            while (($count = $inputStream.Read($buffer, 0, $buffer.Length)) -gt 0) {
                if ($outStream.Length + $count -gt $Candidate.Size -or [DateTime]::UtcNow -gt $deadline) {
                    throw 'Download exceeded the expected size or time limit.'
                }
                $outStream.Write($buffer, 0, $count)
            }
            if ($outStream.Length -ne $Candidate.Size) { throw 'Incomplete installer download.' }
        } finally { $outStream.Dispose(); $inputStream.Dispose() }
    } finally { $response.Dispose() }
}

function Assert-UpdateIdentity([string]$Path, $Candidate, $Config) {
    if ((Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash -ne $Candidate.Hash) {
        throw 'Downloaded installer does not match the release digest.'
    }
    $installer = New-Object -ComObject WindowsInstaller.Installer
    $database = $installer.OpenDatabase($Path, 0)
    try {
        $expected = @{
            UpgradeCode = '{8EB1E550-60BE-4EEB-B18B-FD17869951FB}'; ProductVersion = $Candidate.Version.ToString()
            ProductName = 'AppSandbox'; Manufacturer = 'AppSandbox Project'
        }
        foreach ($key in $expected.Keys) {
            $view = $database.OpenView("SELECT Value FROM Property WHERE Property='$key'")
            $row = $null
            try {
                $view.Execute()
                $row = $view.Fetch()
                if (!$row -or $row.StringData(1) -ne $expected[$key]) { throw "Incorrect MSI $key." }
            } finally {
                if ($row) { [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($row) }
                $view.Close()
                [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($view)
            }
        }
        $summary = $database.SummaryInformation(0)
        try {
            if ($summary.Property(7).Split(';')[0] -ne $Config.Platform) { throw 'Incorrect MSI architecture.' }
        } finally { [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($summary) }
    } finally {
        [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($database)
        [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($installer)
    }
}
