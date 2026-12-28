using System;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Windows.Forms;

[assembly: System.Reflection.AssemblyTitle("Creator Agent")]
[assembly: System.Reflection.AssemblyProduct("Creator Agent")]
[assembly: System.Reflection.AssemblyCompany("Uzer Kayat")]
[assembly: System.Reflection.AssemblyDescription("Creator Agent")]
[assembly: System.Reflection.AssemblyVersion("0.17.202.2039")]
[assembly: System.Reflection.AssemblyFileVersion("0.17.202.2039")]
[assembly: System.Reflection.AssemblyInformationalVersion("0.17.202+2039")]
[assembly: System.Reflection.AssemblyCopyright("Copyright (C) 2026 Uzer Kayat")]

internal static class StableLauncher {
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    static extern int SetCurrentProcessExplicitAppUserModelID(string appID);

    static string ShortHash(string hash) {
        if (String.IsNullOrEmpty(hash)) return "";
        hash = hash.Trim().ToLowerInvariant();
        return hash.Length <= 12 ? hash : hash.Substring(0, 12);
    }

    static string ReadRuntimeHash(string root, string appDir) {
        var runtimeFile = Path.Combine(root, "runtime.txt");
        if (File.Exists(runtimeFile)) {
            var hash = File.ReadAllText(runtimeFile).Trim();
            if (hash.Length > 0) return hash;
        }
        var refFile = Path.Combine(appDir, "data", "runtime-ref.json");
        if (!File.Exists(refFile)) return "";
        var text = File.ReadAllText(refFile);
        var marker = "\"hash\"";
        var at = text.IndexOf(marker, StringComparison.OrdinalIgnoreCase);
        if (at < 0) return "";
        var colon = text.IndexOf(':', at);
        var first = text.IndexOf('"', colon + 1);
        var second = first >= 0 ? text.IndexOf('"', first + 1) : -1;
        if (first < 0 || second < 0) return "";
        return text.Substring(first + 1, second - first - 1).Trim();
    }

    [STAThread]
    static int Main(string[] args) {
        try {
            SetCurrentProcessExplicitAppUserModelID("UzerKayat.CreatorAgent");
            var root = AppDomain.CurrentDomain.BaseDirectory.TrimEnd('\\');
            var current = Path.Combine(root, "current.txt");
            var version = File.Exists(current) ? File.ReadAllText(current).Trim() : "";
            var appDir = Path.Combine(root, "app-" + version);
            var exe = Path.Combine(appDir, "Creator Agent.exe");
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
            var hash = ReadRuntimeHash(root, appDir);
            var runtimeDir = Path.Combine(root, "runtime-" + ShortHash(hash));
            if (hash.Length > 0 && Directory.Exists(runtimeDir)) {
                start.EnvironmentVariables["CREATOR_AGENT_RUNTIME"] = runtimeDir;
            }
            Process.Start(start);
            return 0;
        } catch (Exception e) {
            MessageBox.Show(e.Message, "Creator Agent");
            return 1;
        }
    }
}
