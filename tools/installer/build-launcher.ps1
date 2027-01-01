param([Parameter(Mandatory)][string]$Directory, [Parameter(Mandatory)][ValidatePattern('^\d+\.\d+\.\d+$')][string]$Version)
$ErrorActionPreference = 'Stop'
if ([Environment]::OSVersion.Platform -ne 'Win32NT') { throw 'The Windows launcher requires Windows.' }
$csc = Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$icon = Join-Path $PSScriptRoot '..\..\src\app_win\appsandbox.ico'
$launcher = Join-Path $Directory 'AppSandboxLauncher.exe'
$attributes = Join-Path $Directory 'AssemblyInfo.cs'
[IO.File]::WriteAllText($attributes, ('[assembly: System.Reflection.AssemblyFileVersion("{0}.0")]' -f $Version))
& $csc /nologo /target:winexe /platform:anycpu /reference:System.Windows.Forms.dll "/win32icon:$icon" "/out:$launcher" $attributes (Join-Path $PSScriptRoot 'Launcher.cs')
if ($LASTEXITCODE -ne 0) { throw 'Failed to build the AppSandbox launcher.' }
