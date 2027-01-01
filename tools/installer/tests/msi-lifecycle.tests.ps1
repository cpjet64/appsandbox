[CmdletBinding()]
param([string]$OlderMsi, [string]$NewerMsi, [switch]$DisposableMachine)
if ([Environment]::OSVersion.Platform -ne 'Win32NT') { return }
if (!$DisposableMachine) { return }
$ErrorActionPreference = 'Stop'
$root = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'AppSandbox'
$data = Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'AppSandbox'
$key = 'HKLM:\SOFTWARE\AppSandbox\Installer'
if ((Test-Path -LiteralPath $root) -or (Test-Path -LiteralPath $data) -or
    (Test-Path -LiteralPath $key) -or (Get-Process -Name AppSandbox -ErrorAction SilentlyContinue)) {
    throw 'This lifecycle test requires a disposable Windows machine with no existing AppSandbox installation or VM state.'
}
if (!([Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())).IsInRole('Administrator')) {
    throw 'Run the disposable-machine lifecycle test from an elevated Windows PowerShell.'
}
. (Join-Path $PSScriptRoot 'rollback-fixture.ps1')

function Get-MsiIdentity($Path) {
    $installer = New-Object -ComObject WindowsInstaller.Installer
    $db = $installer.OpenDatabase($Path, 0)
    $values = @{}
    foreach ($name in 'ProductCode','ProductVersion','UpgradeCode') {
        $view = $db.OpenView("SELECT Value FROM Property WHERE Property='$name'")
        $view.Execute()
        $values[$name] = $view.Fetch().StringData(1)
        $view.Close()
    }
    return $values
}

function Invoke-TestMsi([string]$Action, [string]$Target, [int]$Expected = 0, [string]$Log) {
    $argsText = '{0} "{1}" /qn /norestart' -f $Action, $Target
    if ($Log) { $argsText += ' /l*v "{0}"' -f $Log }
    $proc = Start-Process (Join-Path ([Environment]::SystemDirectory) 'msiexec.exe') -ArgumentList $argsText -WindowStyle Hidden -Wait -PassThru
    if ($proc.ExitCode -ne $Expected) { throw "msiexec $Action returned $($proc.ExitCode), expected $Expected." }
}

$older = (Get-Item -LiteralPath $OlderMsi).FullName
$newer = (Get-Item -LiteralPath $NewerMsi).FullName
$a = Get-MsiIdentity $older
$b = Get-MsiIdentity $newer
if ($a.UpgradeCode -ne '{8EB1E550-60BE-4EEB-B18B-FD17869951FB}' -or $b.UpgradeCode -ne $a.UpgradeCode -or
    [version]$b.ProductVersion -le [version]$a.ProductVersion) { throw 'Pass two increasing AppSandbox releases.' }
$failed = Join-Path ([IO.Path]::GetDirectoryName($newer)) ("rollback-fixture-{0}.msi" -f [guid]::NewGuid())
$log = [IO.Path]::ChangeExtension($failed, '.log')
$sentinels = @((Join-Path $root 'cuda\installer-fixture'), (Join-Path $root 'd3dlayers\installer-fixture'), (Join-Path $data 'installer-fixture'))
try {
    Invoke-TestMsi '/i' $older
    $hostExe = Join-Path $root 'AppSandbox.exe'
    $previousHash = (Get-FileHash -LiteralPath $hostExe).Hash
    foreach ($file in $sentinels) {
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($file))
        [IO.File]::WriteAllText($file, 'preserve')
    }
    $created = $false
    $busy = [Threading.Mutex]::new($false, 'Global\AppSandboxCoreHost', [ref]$created)
    try {
        if (!$created) { throw 'Unexpected active host on the test machine.' }
        Invoke-TestMsi '/i' $newer 1603
    } finally { $busy.Dispose() }
    Add-FixtureFailure $newer $failed
    Invoke-TestMsi '/i' $failed 1603 $log
    $events = [IO.File]::ReadAllText($log)
    if ($events -notmatch '(?s): RemoveExistingProducts\. [^\r\n]* 1\..*?: FailLifecycleFixture\. [^\r\n]* 3\.') {
        throw "The log did not confirm removal of the old product followed by the intended failure. See $log"
    }
    $installer = New-Object -ComObject WindowsInstaller.Installer
    if ($installer.ProductState($a.ProductCode) -ne 5 -or $installer.ProductState($b.ProductCode) -ne -1) {
        throw 'Rollback did not restore the original Windows Installer registration.'
    }
    if ((Get-FileHash -LiteralPath $hostExe).Hash -ne $previousHash -or
        (Get-ItemProperty -LiteralPath $key).Version -ne $a.ProductVersion -or
        (Test-Path -LiteralPath "$key\Maintenance")) { throw 'MSI rollback did not restore the original installation.' }
    Invoke-TestMsi '/i' $newer
    if ((Get-ItemProperty -LiteralPath $key).Version -ne $b.ProductVersion) { throw 'Upgrade version mismatch.' }
    $repairFile = Join-Path $root 'web\index.html'
    $hash = (Get-FileHash -LiteralPath $repairFile).Hash
    [IO.File]::Delete($repairFile)
    Invoke-TestMsi '/fa' $newer
    if ((Get-FileHash -LiteralPath $repairFile).Hash -ne $hash) { throw 'Repair did not restore packaged bytes.' }
    Invoke-TestMsi '/i' $older 1603
    Invoke-TestMsi '/x' $b.ProductCode
    if ([IO.File]::Exists($hostExe)) { throw 'Uninstall retained the host executable.' }
    $after = Get-ItemProperty -LiteralPath $key -ErrorAction SilentlyContinue
    if ($after.Version -or $after.Directory -or $after.Platform -or (Test-Path -LiteralPath "$key\Maintenance")) {
        throw 'Uninstall retained installer registration or the maintenance marker.'
    }
    foreach ($file in $sentinels) {
        if ([IO.File]::ReadAllText($file) -ne 'preserve') { throw "Uninstall changed $file." }
    }
    foreach ($file in $sentinels) { [IO.File]::Delete($file) }
    foreach ($dir in (Join-Path $root 'cuda'), (Join-Path $root 'd3dlayers'), $data, $root) {
        if ([IO.Directory]::Exists($dir) -and ![IO.Directory]::GetFileSystemEntries($dir).Count) {
            [IO.Directory]::Delete($dir)
        }
    }
    [IO.File]::Delete($log)
    Write-Host 'First install, busy-host refusal, upgrade rollback, upgrade, repair, downgrade refusal, uninstall and state preservation passed.'
} finally { if ([IO.File]::Exists($failed)) { [IO.File]::Delete($failed) } }
