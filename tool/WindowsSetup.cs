using System;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Reflection;
using System.Windows.Forms;
using Microsoft.Win32;

[assembly:AssemblyTitle("Creator Agent Setup")]
[assembly:AssemblyVersion("0.13.5.0")]
[assembly:AssemblyFileVersion("0.13.5.19")]
[assembly:AssemblyInformationalVersion("0.13.5")]
internal static class Setup {
    const string Version = "0.13.5";
    const string App = "Creator Agent";
    const string Key = @"Software\Microsoft\Windows\CurrentVersion\Uninstall\CreatorAgent";
    static readonly string InstallBase = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Programs", App);
    static readonly string Root = Path.Combine(InstallBase, Version);
    static readonly string Exe = Path.Combine(Root, App + ".exe");
    static readonly string Uninstaller = Path.Combine(Root, "Uninstall.exe");
    static readonly string[] Links = {
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory), App + ".lnk"),
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Programs), App + ".lnk")
    };
    static string Destination(string relative) {
        string f = Path.GetFullPath(Path.Combine(Root, relative.Replace('/', '\\')));
        if (!f.StartsWith(Root + "\\", StringComparison.OrdinalIgnoreCase)) throw new IOException("Invalid package path.");
        return f;
    }
    static bool IsCreatorAgentTarget(string target) {
        if (String.IsNullOrEmpty(target)) return false;
        return target.StartsWith(InstallBase + "\\", StringComparison.OrdinalIgnoreCase) &&
               String.Equals(Path.GetFileName(target), App + ".exe", StringComparison.OrdinalIgnoreCase);
    }
    static void Shortcuts(bool create) {
        dynamic shell = Activator.CreateInstance(Type.GetTypeFromProgID("WScript.Shell"));
        foreach (var path in Links) {
            dynamic link = shell.CreateShortcut(path);
            if (create) {
                string existing = File.Exists(path) ? (string)link.TargetPath : "";
                if (File.Exists(path) && !IsCreatorAgentTarget(existing)) continue;
                link.TargetPath = Exe;
                link.WorkingDirectory = Root;
                link.IconLocation = Exe + ",0";
                link.Description = "Open Creator Agent " + Version + " (OpenClaw)";
                link.Save();
            } else if (File.Exists(path) && String.Equals((string)link.TargetPath, Exe, StringComparison.OrdinalIgnoreCase)) {
                File.Delete(path);
            }
        }
    }
    static void CheckClosed() {
        foreach (var proc in Process.GetProcessesByName(App)) {
            throw new IOException("Creator Agent is currently running (PID " + proc.Id + "). Close it cleanly before upgrading.");
        }
        if (File.Exists(Exe)) using (File.Open(Exe, FileMode.Open, FileAccess.ReadWrite, FileShare.None)) {}
    }
    static void Install() {
        CheckClosed();
        Directory.CreateDirectory(Root);
        using (var stream = Assembly.GetExecutingAssembly().GetManifestResourceStream("payload"))
        using (var archive = new ZipArchive(stream, ZipArchiveMode.Read)) {
            foreach (var item in archive.Entries) {
                if (item.Name.Length == 0) continue;
                var file = Destination(item.FullName);
                Directory.CreateDirectory(Path.GetDirectoryName(file));
                using (var input = item.Open())
                using (var output = File.Create(file)) input.CopyTo(output);
            }
        }
        if (!File.Exists(Exe) || !File.Exists(Uninstaller)) throw new IOException("Incomplete application package.");
        Shortcuts(true);
        using (var entry = Registry.CurrentUser.CreateSubKey(Key)) {
            entry.SetValue("DisplayName", App);
            entry.SetValue("DisplayVersion", Version);
            entry.SetValue("DisplayIcon", Exe);
            entry.SetValue("InstallLocation", Root);
            entry.SetValue("UninstallString", "\"" + Uninstaller + "\"");
            entry.SetValue("NoModify", 1);
            entry.SetValue("NoRepair", 1);
        }
    }
    static void Remove() {
        CheckClosed();
        Shortcuts(false);
        using (var stream = Assembly.GetExecutingAssembly().GetManifestResourceStream("files"))
        using (var reader = new StreamReader(stream)) {
            string name;
            while ((name = reader.ReadLine()) != null) {
                var file = Destination(name);
                if (File.Exists(file)) File.Delete(file);
                var dir = Path.GetDirectoryName(file);
                while (dir.Length > Root.Length && Directory.Exists(dir) && Directory.GetFileSystemEntries(dir).Length == 0) {
                    Directory.Delete(dir);
                    dir = Path.GetDirectoryName(dir);
                }
            }
        }
        using (var entry = Registry.CurrentUser.OpenSubKey(Key)) {
            if (entry != null && String.Equals((string)entry.GetValue("InstallLocation"), Root, StringComparison.OrdinalIgnoreCase)) {
                Registry.CurrentUser.DeleteSubKey(Key, false);
            }
        }
        if (File.Exists(Uninstaller)) File.Delete(Uninstaller);
        if (Directory.Exists(Root) && Directory.GetFileSystemEntries(Root).Length == 0) Directory.Delete(Root);
    }
    [STAThread] static int Main(string[] args) {
        Application.EnableVisualStyles();
        bool quiet = Array.IndexOf(args, "/quiet") >= 0;
        try {
#if UNINSTALL
            if (Array.IndexOf(args, "/finish") < 0) {
                if (MessageBox.Show("Uninstall Creator Agent " + Version + "? Your projects, exports, backups and provider sign-ins will remain on this PC. Earlier builds under Programs\\Creator Agent are kept.", App, MessageBoxButtons.YesNo, MessageBoxIcon.Question) != DialogResult.Yes) return 0;
                var tmp = Path.Combine(Path.GetTempPath(), "CreatorAgent-Remove-" + Guid.NewGuid().ToString("N") + ".exe");
                File.Copy(Application.ExecutablePath, tmp);
                Process.Start(new ProcessStartInfo(tmp, "/finish") { WorkingDirectory = Path.GetTempPath(), UseShellExecute = false });
                return 0;
            }
            System.Threading.Thread.Sleep(800);
            Remove();
            MessageBox.Show("Creator Agent " + Version + " has been uninstalled.", App);
#else
            if (!quiet && MessageBox.Show("Install Creator Agent " + Version + " for this Windows account?\n\n" + Root + "\n\nUpdates desktop and Start menu shortcuts. Your local workspace and previous builds are preserved.", App, MessageBoxButtons.OKCancel, MessageBoxIcon.Information) != DialogResult.OK) return 0;
            Install();
            if (!quiet) Process.Start(new ProcessStartInfo(Exe) { WorkingDirectory = Root });
#endif
            return 0;
        } catch (Exception e) {
            if (!quiet) MessageBox.Show("Close Creator Agent and try again.\n\n" + e.Message, App, MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }
}
