# AppSandbox Windows installer

The installer places AppSandbox in `%ProgramFiles%\AppSandbox` for all users. Choose the x64 MSI for Intel or AMD, or the ARM64 MSI for a Windows on Arm PC. Shut down your VMs and exit AppSandbox, including its tray icon or headless host, before installing, repairing, updating, or uninstalling.

## Using an existing portable installation

The installed host reads the same `%ProgramData%\AppSandbox` catalog as the portable host. Your VM disks, saved state, SSH keys, and custom disk locations stay in place. Keep the portable folder until you have opened the installed host and checked your VM list.

To reuse optional GPU files when moving from portable to MSI, exit both hosts. Copy the existing `cuda` and `d3dlayers` directories beside the installed `AppSandbox.exe` before its first launch. Leave the source copies in place. If a destination already exists, keep its contents and review any conflicting files before copying. Future MSI updates, repairs, and removal leave both directories in place.

To remain portable, extract an updater-enabled ZIP into a folder your Windows account can write. For a first migration from an older ZIP, keep the original extraction and copy any optional GPU directories into the new folder. Subsequent updates run in place. The release manifest identifies package-owned files. A conflict with a local edit or an unknown file stops the update and names the path.

## Updating and removing

The installer and portable GUI check the latest stable release of `jamesstringer90/appsandbox` when a check is due. The default interval is one day. Checks continue while that GUI session is open. Offline launches still open the host. A direct GUI launch starts its monitor as the interactive desktop user when Windows makes that user’s token available. Headless sessions skip the network check.

The prompt shows the maintainer’s GitHub release notes. Choose **Update now**, **Update after exit** for a running host, or **Defer** for one hour, one day, or seven days. The installed edition selects the MSI. The portable edition selects the ZIP. If the matching asset is still pending, you can read the notes and defer. **View release on GitHub** opens the original page.

Open **AppSandbox update settings** from Start or **Update settings** in the portable `AppSandboxLauncher.exe`. Choose a check interval between one minute and 30 days. Clear **Enable update checks** to turn off both automatic and manual checks for your Windows account. With checks enabled, **Check for updates** lets you revisit a deferred update immediately.

The MSI is unsigned. Update provenance comes from upstream GitHub release metadata over HTTPS. After elevation, the updater rechecks the selected version and digest, downloads into the protected installation directory, and verifies SHA-256, MSI product identity, version, and architecture before running Windows Installer.

Portable updates run with your normal user permissions. They verify the release ZIP, executable version and architecture, and per-file hashes. A transaction journal and backups protect the old copy while files are replaced. If an interruption leaves the host executable unavailable, open `AppSandboxLauncher.exe` to recover. The updater leaves GPU caches, custom files, and VM storage in place.

Use **Settings → Apps → Installed apps → AppSandbox → Uninstall** to remove packaged files and shortcuts. Windows Installer handles rollback on failed upgrades. If interrupted setup leaves a maintenance message, rerun the installer. Guest tools and drivers inside existing VMs use the separate **VM Upgrade** procedure in the main README.

## Building

The packager uses WiX 5.0.2 and the Windows .NET Framework compiler. Put `wix.exe` on the build shell’s PATH, or set `ASB_WIX` to its full path. A repository-local copy of the `wix` 5.0.2 NuGet package also works with `ASB_WIX` pointing to `tools\net6.0\any\wix.dll` and a compatible .NET runtime.

The Windows release command in `tools\sign\make-release.ps1` packages both the portable ZIP and the unsigned MSI from the same staged files. Its existing signing path applies to the portable release payload. The installer build does not sign the MSI.

For a standalone build, start with the flat portable release ZIP matching `Directory.Build.props`. The following command builds the host and core from this checkout with the Visual Studio C++ v143 toolset, takes the guest payload and drivers from the ZIP, and writes both artifacts under `bin\windows-installer`. The ZIP filename selects x64 or ARM64.

```powershell
.\tools\installer\build-from-zip.ps1 -PortableZip .\AppSandbox-0.1.21-win-x64.zip
```

Attach both `AppSandbox-<major.minor.patch>-win-<arch>.zip` and `AppSandbox-<major.minor.patch>-win-<arch>.msi` for each architecture to the upstream release tagged `v<major.minor.patch>`. Increase one of these three version fields for each update. GitHub supplies the SHA-256 asset digests consumed by the updater.

To package an existing clean flat release stage, use the lower-level command with an existing output directory. Build the host from the installer-capable source first. The packager verifies its maintenance capability, architecture, and version.

```powershell
.\tools\installer\build-installer.ps1 -Stage .\bin\Release\_package\AppSandbox -OutputDirectory .\bin\Release -Platform x64 -Version 0.1.21
```

## Validation

Run `wix msi validate <msi>` and extract an administrative image with `msiexec /a <msi> /qn TARGETDIR=<empty-directory>`. Run the Windows-only suite against the release pair. Pass the administrative image to verify that every common ZIP and MSI file is byte-identical.

```powershell
.\tools\installer\tests\run-tests.ps1 -Msi .\bin\Release\AppSandbox-0.1.21-win-x64.msi -PortableZip .\bin\Release\AppSandbox-0.1.21-win-x64.zip -AdministrativeImage .\obj\msi-layout
```

On a clean disposable Windows machine, run the lifecycle test in elevated Windows PowerShell with two increasing releases of the same architecture. It exercises install, busy-host refusal, upgrade rollback, successful upgrade, repair, downgrade refusal, uninstall, and preservation of local GPU files and a ProgramData sentinel.

```powershell
.\tools\installer\tests\msi-lifecycle.tests.ps1 -DisposableMachine -OlderMsi .\older.msi -NewerMsi .\newer.msi
```

For hands-on validation on each architecture, save a VM, accept an update through the GUI, reopen the VM, and verify the saved state.
