using Microsoft.Win32;
using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Security.AccessControl;
using System.Threading;

// Embedded in the MSI. The elevated deferred action sets a volatile flag
// before inspecting the mutex. Commit and rollback both remove the flag.
internal static class Maintenance
{
    private const string Key = @"SOFTWARE\AppSandbox\Installer\Maintenance";
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool IsWow64Process2(IntPtr handle, out ushort processMachine, out ushort nativeMachine);

    private static bool HostIsIdle()
    {
        try
        {
            using (Mutex.OpenExisting(@"Global\AppSandboxCoreHost", MutexRights.Synchronize))
                return false;
        }
        catch (WaitHandleCannotBeOpenedException)
        {
            return true;
        }
    }

    private static int Main(string[] args)
    {
        try
        {
            if (args.Length != 1) return 1;
            if (args[0] == "check-x64" || args[0] == "check-arm64")
            {
                ushort emulated, native;
                using (var process = Process.GetCurrentProcess())
                    if (!IsWow64Process2(process.Handle, out emulated, out native)) return 1;
                int required = args[0] == "check-x64" ? 0x8664 : 0xaa64;
                return native == required && HostIsIdle() ? 0 : 1;
            }
            using (var machine = RegistryKey.OpenBaseKey(RegistryHive.LocalMachine, RegistryView.Registry64))
            {
                if (args[0] == "end")
                {
                    machine.DeleteSubKey(Key, false);
                    return 0;
                }
                if (args[0] != "begin") return 1;
                using (var product = machine.CreateSubKey(@"SOFTWARE\AppSandbox\Installer"))
                using (var marker = product.CreateSubKey("Maintenance",
                    RegistryKeyPermissionCheck.ReadWriteSubTree, RegistryOptions.Volatile))
                    marker.SetValue("Active", 1, RegistryValueKind.DWord);
                return HostIsIdle() ? 0 : 1;
            }
        }
        catch (Exception error)
        {
            Console.Error.WriteLine(error.Message);
            return 1;
        }
    }
}
