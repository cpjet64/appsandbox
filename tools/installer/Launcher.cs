using System;
using System.Diagnostics;
using System.IO;
using System.Security.Principal;
using System.Windows.Forms;

internal static class Launcher
{
    [STAThread]
    private static int Main(string[] args)
    {
        bool check = args.Length == 1 && args[0] == "--check";
        bool settings = args.Length == 1 && args[0] == "--settings";
        int pid = 0;
        bool monitor = args.Length == 2 && args[0] == "--monitor" && int.TryParse(args[1], out pid) && pid > 0;
        if (args.Length != 0 && !check && !settings && !monitor) return 1;
        using (var identity = WindowsIdentity.GetCurrent())
        {
            if (new WindowsPrincipal(identity).IsInRole(WindowsBuiltInRole.Administrator))
            {
                MessageBox.Show("Open the launcher as your normal Windows user. AppSandbox requests its own elevation.",
                                "AppSandbox launcher", MessageBoxButtons.OK, MessageBoxIcon.Information);
                return 1;
            }
        }
        var directory = AppDomain.CurrentDomain.BaseDirectory;
        string mode = " -Launch";
        if (monitor) mode = " -MonitorHost " + pid;
        else if (settings) mode = " -Settings";
        else if (check) mode = "";
        else if (File.Exists(Path.Combine(directory, "portable-release.json")) ||
                 Directory.Exists(Path.Combine(directory, ".appsandbox-transaction"))) mode = " -PortableMenu";
        var script = Path.Combine(directory, "host-update.ps1");
        var shell = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe");
        try
        {
            using (Process.Start(new ProcessStartInfo {
                FileName = shell,
                // Explorer can preserve the Internet zone on unsigned scripts
                // extracted from the ZIP. Scope execution policy to this
                // non-elevated child. Group Policy still takes precedence.
                Arguments = "-NoLogo -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File \"" +
                            script + "\"" + mode,
                UseShellExecute = false,
                CreateNoWindow = true,
                WorkingDirectory = directory
            })) { }
            return 0;
        }
        catch (Exception error)
        {
            MessageBox.Show(error.Message, "AppSandbox launcher", MessageBoxButtons.OK, MessageBoxIcon.Warning);
            return 1;
        }
    }
}
