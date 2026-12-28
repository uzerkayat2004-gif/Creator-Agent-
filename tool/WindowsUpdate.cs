using System;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Collections.Generic;
using System.Linq;
using System.Reflection;
using System.Threading;
using Microsoft.Win32;

[assembly: System.Reflection.AssemblyTitle("Creator Agent Update")]
[assembly: System.Reflection.AssemblyProduct("Creator Agent")]
[assembly: System.Reflection.AssemblyCompany("Uzer Kayat")]
[assembly: System.Reflection.AssemblyVersion("0.17.202.2039")]
[assembly: System.Reflection.AssemblyFileVersion("0.17.202.2039")]
[assembly: System.Reflection.AssemblyInformationalVersion("0.17.202+2039")]

internal static class ComponentUpdate {
    static readonly string App = "Creator Agent";
    static string previousCurrent = "";
    static string previousRuntime = "";

    static string LongPath(string path) {
        string full = Path.GetFullPath(path);
        if (full.StartsWith(@"\\?\", StringComparison.Ordinal)) return full;
        if (full.StartsWith(@"\\", StringComparison.Ordinal)) return @"\\?\UNC\" + full.Substring(2);
        return @"\\?\" + full;
    }

    static bool DirExists(string path) {
        return Directory.Exists(LongPath(path)) || Directory.Exists(path);
    }

    static bool FileExists(string path) {
        return File.Exists(LongPath(path)) || File.Exists(path);
    }

    static void Log(string message) {
        try {
            var path = Path.Combine(Path.GetTempPath(), "CreatorAgentSetup.log");
            File.AppendAllText(path, DateTime.Now.ToString("o") + " update " + message + Environment.NewLine);
        } catch { }
    }

    static string Arg(string[] args, string name) {
        for (var i = 0; i < args.Length - 1; i++) {
            if (String.Equals(args[i], name, StringComparison.OrdinalIgnoreCase)) return args[i + 1];
        }
        return "";
    }

    static string ShortHash(string hash) {
        hash = (hash ?? "").Trim().ToLowerInvariant();
        return hash.Length <= 12 ? hash : hash.Substring(0, 12);
    }

    static bool IsLink(string path) {
        return (File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0;
    }

    // Removes a linked folder itself and never what it points at.
    static void DeleteTree(string dir) {
        if (!DirExists(dir)) return;
        string root = LongPath(dir);
        try {
            if (!IsLink(root)) {
                foreach (var file in Directory.GetFiles(root)) {
                    try { File.SetAttributes(file, FileAttributes.Normal); } catch { }
                    try { File.Delete(file); } catch { }
                }
                foreach (var sub in Directory.GetDirectories(root)) DeleteTree(sub);
            }
            Directory.Delete(root, false);
        } catch { }
    }

    static string Destination(string root, string relative) {
        string rel = relative.Replace('/', '\\');
        if (rel.IndexOf(':') >= 0 || rel.StartsWith("\\", StringComparison.Ordinal)) {
            throw new IOException("Invalid package path.");
        }
        string f = Path.GetFullPath(Path.Combine(root, rel));
        string r = Path.GetFullPath(root);
        if (!f.StartsWith(r + "\\", StringComparison.OrdinalIgnoreCase) && !String.Equals(f, r, StringComparison.OrdinalIgnoreCase)) {
            throw new IOException("Invalid package path.");
        }
        return f;
    }

    static void ExtractZip(string zip, string dest) {
        Directory.CreateDirectory(LongPath(dest));
        using (var archive = ZipFile.OpenRead(zip)) {
            foreach (var item in archive.Entries) {
                if (item.Name.Length == 0) continue;
                var file = Destination(dest, item.FullName);
                Directory.CreateDirectory(LongPath(Path.GetDirectoryName(file)));
                item.ExtractToFile(LongPath(file), true);
            }
        }
    }

    static void WaitForApp() {
        try {
            using (var quit = EventWaitHandle.OpenExisting("Local\\CreatorAgent_Quit")) quit.Set();
        } catch { }
        var deadline = DateTime.UtcNow.AddSeconds(20);
        while (DateTime.UtcNow < deadline) {
            var running = Process.GetProcessesByName(App);
            if (running.Length == 0) return;
            foreach (var proc in running) {
                try { proc.CloseMainWindow(); } catch { }
            }
            Thread.Sleep(400);
        }
        foreach (var proc in Process.GetProcessesByName(App)) {
            if (!proc.HasExited) throw new IOException("Creator Agent is still running (PID " + proc.Id + "). Close it and try again.");
        }
    }

    static void Hide(string dir) {
        if (!DirExists(dir)) return;
        var info = new DirectoryInfo(dir);
        info.Attributes |= FileAttributes.Hidden;
    }

    static void WriteHiddenFile(string path, string contents) {
        try {
            if (File.Exists(path) || File.Exists(LongPath(path))) {
                try { File.SetAttributes(path, FileAttributes.Normal); } catch { }
                try { File.SetAttributes(LongPath(path), FileAttributes.Normal); } catch { }
            }
        } catch { }
        File.WriteAllText(path, contents ?? "");
        try { File.SetAttributes(path, FileAttributes.Hidden); } catch { }
    }

    static void CopyDir(string src, string dst) {
        Directory.CreateDirectory(LongPath(dst));
        foreach (var file in Directory.GetFiles(LongPath(src))) {
            File.Copy(file, LongPath(Path.Combine(dst, Path.GetFileName(file))), true);
        }
        foreach (var dir in Directory.GetDirectories(LongPath(src))) {
            CopyDir(dir, Path.Combine(dst, Path.GetFileName(dir.TrimEnd('\\'))));
        }
    }

    static long DirectorySize(string dir) {
        if (!DirExists(dir)) return 0;
        long total = 0;
        foreach (var file in Directory.GetFiles(LongPath(dir), "*", SearchOption.AllDirectories)) {
            try { total += new FileInfo(file).Length; } catch { }
        }
        return total;
    }

    static void RefreshInstallMetadata(string installBase, string payloadRoot, string version) {
        var uninstallSrc = Path.Combine(payloadRoot, "Uninstall.exe");
        var uninstaller = Path.Combine(installBase, "Uninstall.exe");
        if (FileExists(uninstallSrc)) File.Copy(LongPath(uninstallSrc), uninstaller, true);
        var uninstallConfig = Path.Combine(payloadRoot, "Uninstall.exe.config");
        if (FileExists(uninstallConfig)) File.Copy(LongPath(uninstallConfig), uninstaller + ".config", true);
        var docsSrc = Path.Combine(payloadRoot, "docs");
        var docsDst = Path.Combine(installBase, "docs");
        if (DirExists(docsSrc)) {
            if (DirExists(docsDst)) DeleteTree(docsDst);
            CopyDir(docsSrc, docsDst);
        }
        try {
            using (var entry = Registry.CurrentUser.CreateSubKey(@"Software\Microsoft\Windows\CurrentVersion\Uninstall\CreatorAgent")) {
                if (entry == null) return;
                entry.SetValue("DisplayVersion", version);
                entry.SetValue("EstimatedSize", (int)Math.Max(1, DirectorySize(installBase) / 1024), RegistryValueKind.DWord);
                entry.SetValue("InstallLocation", installBase);
                entry.SetValue("DisplayIcon", Path.Combine(installBase, App + ".exe") + ",0");
            }
        } catch (Exception e) {
            Log("Registry update skipped: " + e.Message);
        }
    }

    static void PruneOldRuntimes(string installBase, string keepName) {
        foreach (var dir in Directory.GetDirectories(installBase)) {
            var name = Path.GetFileName(dir);
            if (!name.StartsWith("runtime-", StringComparison.OrdinalIgnoreCase)) continue;
            if (String.Equals(name, keepName, StringComparison.OrdinalIgnoreCase)) continue;
            try { DeleteTree(dir); } catch (Exception e) { Log("Runtime prune skip " + name + ": " + e.Message); }
        }
    }

    static int RelaunchFromTemp(string[] args, string installBase) {
        var tempRoot = Path.Combine(Path.GetTempPath(), "CreatorAgent-Update");
        Directory.CreateDirectory(tempRoot);
        var dest = Path.Combine(tempRoot, "Update.exe");
        var self = Assembly.GetExecutingAssembly().Location;
        File.Copy(self, dest, true);
        if (File.Exists(self + ".config")) File.Copy(self + ".config", dest + ".config", true);
        var forwarded = new List<string>();
        var hasRoot = false;
        for (var i = 0; i < args.Length; i++) {
            forwarded.Add(args[i].IndexOf(' ') >= 0 ? "\"" + args[i] + "\"" : args[i]);
            if (String.Equals(args[i], "/root", StringComparison.OrdinalIgnoreCase)) hasRoot = true;
        }
        if (!hasRoot) {
            forwarded.Add("/root");
            forwarded.Add("\"" + installBase + "\"");
        }
        Process.Start(new ProcessStartInfo(dest, String.Join(" ", forwarded)) {
            WorkingDirectory = tempRoot,
            UseShellExecute = false,
        });
        return 0;
    }

    static int Main(string[] args) {
        var helperDir = AppDomain.CurrentDomain.BaseDirectory.TrimEnd('\\');
        var installBase = Arg(args, "/root");
        if (String.IsNullOrEmpty(installBase)) {
            installBase = Directory.GetParent(helperDir).FullName;
        }
        var tempRoot = Path.Combine(Path.GetTempPath(), "CreatorAgent-Update").TrimEnd('\\');
        if (!helperDir.StartsWith(tempRoot, StringComparison.OrdinalIgnoreCase)) {
            return RelaunchFromTemp(args, installBase);
        }
        var currentFile = Path.Combine(installBase, "current.txt");
        var runtimeFile = Path.Combine(installBase, "runtime.txt");
        var staging = Path.Combine(installBase, "~new");
        var rollback = Path.Combine(installBase, "~old");
        var runtimeStage = Path.Combine(installBase, "~rt");
        try {
            var appZip = Arg(args, "/appzip");
            var runtimeZip = Arg(args, "/runtimezip");
            var version = Arg(args, "/version");
            var hash = Arg(args, "/hash").Trim().ToLowerInvariant();
            bool relaunch = Array.IndexOf(args, "/relaunch") >= 0;
            if (String.IsNullOrEmpty(appZip) || String.IsNullOrEmpty(version) || String.IsNullOrEmpty(hash)) {
                throw new IOException("Update.exe needs /appzip, /version, and /hash.");
            }
            WaitForApp();
            previousCurrent = FileExists(currentFile) ? File.ReadAllText(currentFile).Trim() : "";
            previousRuntime = FileExists(runtimeFile) ? File.ReadAllText(runtimeFile).Trim() : "";
            Log("Apply " + version + " runtime " + ShortHash(hash) + " previous=" + previousCurrent);
            if (DirExists(staging)) DeleteTree(staging);
            ExtractZip(appZip, staging);
            if (!FileExists(Path.Combine(staging, App + ".exe"))) throw new IOException("Incomplete application package.");
            var runtimeDir = Path.Combine(installBase, "runtime-" + ShortHash(hash));
            var runtimeReady = DirExists(runtimeDir) && FileExists(Path.Combine(runtimeDir, "python", "python.exe"));
            if (!runtimeReady) {
                if (String.IsNullOrEmpty(runtimeZip) || !FileExists(runtimeZip)) {
                    throw new IOException("The required runtime component is missing.");
                }
                if (DirExists(runtimeStage)) DeleteTree(runtimeStage);
                ExtractZip(runtimeZip, runtimeStage);
                if (!FileExists(Path.Combine(runtimeStage, "python", "python.exe"))) {
                    throw new IOException("Incomplete runtime package.");
                }
                if (DirExists(runtimeDir)) DeleteTree(runtimeDir);
                Directory.Move(runtimeStage, runtimeDir);
                Hide(runtimeDir);
            }
            var payloadRoot = Path.Combine(installBase, "app-" + version);
            if (DirExists(rollback)) DeleteTree(rollback);
            if (DirExists(payloadRoot)) Directory.Move(payloadRoot, rollback);
            else if (!String.IsNullOrEmpty(previousCurrent)) {
                var previousPayload = Path.Combine(installBase, "app-" + previousCurrent);
                if (DirExists(previousPayload) && !String.Equals(previousPayload, payloadRoot, StringComparison.OrdinalIgnoreCase)) {
                    Directory.Move(previousPayload, rollback);
                }
            }
            Directory.Move(staging, payloadRoot);
            Hide(payloadRoot);
            WriteHiddenFile(currentFile, version);
            WriteHiddenFile(runtimeFile, hash);
            var launcherSrc = Path.Combine(payloadRoot, "Launcher.exe");
            var launcher = Path.Combine(installBase, App + ".exe");
            if (FileExists(launcherSrc)) File.Copy(LongPath(launcherSrc), launcher, true);
            RefreshInstallMetadata(installBase, payloadRoot, version);
            if (DirExists(rollback)) DeleteTree(rollback);
            foreach (var dir in Directory.GetDirectories(installBase)) {
                var name = Path.GetFileName(dir);
                if (!name.StartsWith("app-", StringComparison.OrdinalIgnoreCase)) continue;
                if (name == "app-" + version) continue;
                try { DeleteTree(dir); } catch { }
            }
            PruneOldRuntimes(installBase, "runtime-" + ShortHash(hash));
            Log("Apply " + version + " succeeded.");
            if (relaunch) Process.Start(new ProcessStartInfo(launcher) { WorkingDirectory = installBase });
            return 0;
        } catch (Exception e) {
            Log("FAILED: " + e.Message);
            try {
                if (DirExists(rollback) && !String.IsNullOrEmpty(previousCurrent)) {
                    var previousPayload = Path.Combine(installBase, "app-" + previousCurrent);
                    if (!DirExists(previousPayload)) Directory.Move(rollback, previousPayload);
                }
                if (DirExists(staging)) DeleteTree(staging);
                if (DirExists(runtimeStage)) DeleteTree(runtimeStage);
                if (!String.IsNullOrEmpty(previousCurrent)) WriteHiddenFile(currentFile, previousCurrent);
                if (!String.IsNullOrEmpty(previousRuntime)) WriteHiddenFile(runtimeFile, previousRuntime);
            } catch (Exception rollbackError) { Log("Rollback failed: " + rollbackError.Message); }
            return 1;
        }
    }
}
