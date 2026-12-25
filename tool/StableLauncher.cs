using System;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Windows.Forms;

[assembly: System.Reflection.AssemblyTitle("Creator Agent")]
[assembly: System.Reflection.AssemblyProduct("Creator Agent")]
[assembly: System.Reflection.AssemblyCompany("Uzer Kayat")]
[assembly: System.Reflection.AssemblyDescription("Creator Agent")]
[assembly: System.Reflection.AssemblyVersion("0.14.1.0")]
[assembly: System.Reflection.AssemblyFileVersion("0.14.1.21")]
[assembly: System.Reflection.AssemblyInformationalVersion("0.14.1")]
[assembly: System.Reflection.AssemblyCopyright("Copyright (C) 2026 Uzer Kayat")]

internal static class StableLauncher {
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    static extern int SetCurrentProcessExplicitAppUserModelID(string appID);

    [STAThread]
    static int Main(string[] args) {
        try {
            SetCurrentProcessExplicitAppUserModelID("UzerKayat.CreatorAgent");
            var root = AppDomain.CurrentDomain.BaseDirectory.TrimEnd('\\');
            var current = Path.Combine(root, "current.txt");
            var version = File.Exists(current) ? File.ReadAllText(current).Trim() : "";
            var exe = Path.Combine(root, "app-" + version, "Creator Agent.exe");
            if (!File.Exists(exe)) {
                MessageBox.Show("Creator Agent is missing its current version folder. Reinstall from Creator-Agent-Setup.exe.", "Creator Agent");
                return 1;
            }
            var quoted = new string[args.Length];
            for (var i = 0; i < args.Length; i++) {
                quoted[i] = args[i].IndexOf(' ') >= 0 ? "\"" + args[i] + "\"" : args[i];
            }
            var start = new ProcessStartInfo(exe) {
                WorkingDirectory = Path.GetDirectoryName(exe),
                UseShellExecute = false,
                Arguments = string.Join(" ", quoted),
            };
            Process.Start(start);
            return 0;
        } catch (Exception e) {
            MessageBox.Show(e.Message, "Creator Agent");
            return 1;
        }
    }
}
