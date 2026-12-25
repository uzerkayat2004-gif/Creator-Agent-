using System;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;
using System.Threading;
using System.Windows.Forms;
using Microsoft.Win32;

[assembly: AssemblyTitle("Creator Agent Setup")]
[assembly: AssemblyProduct("Creator Agent")]
[assembly: AssemblyCompany("Uzer Kayat")]
[assembly: AssemblyVersion("0.14.0.0")]
[assembly: AssemblyFileVersion("0.14.0.20")]
[assembly: AssemblyInformationalVersion("0.14.0")]
internal static class Setup {
    const string Version = "0.14.0";
    const string App = "Creator Agent";
    const string Publisher = "Uzer Kayat";
    const string AppId = "UzerKayat.CreatorAgent";
    const string Key = @"Software\Microsoft\Windows\CurrentVersion\Uninstall\CreatorAgent";
    static readonly string InstallBase = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Programs", App);
    static readonly string PayloadRoot = Path.Combine(InstallBase, "app-" + Version);
    static readonly string Launcher = Path.Combine(InstallBase, App + ".exe");
    static readonly string Uninstaller = Path.Combine(InstallBase, "Uninstall.exe");
    static readonly string CurrentFile = Path.Combine(InstallBase, "current.txt");
    static string previousCurrent = "";
    static readonly string[] Links = {
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory), App + ".lnk"),
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Programs), App + ".lnk")
    };

    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    static extern int SetCurrentProcessExplicitAppUserModelID(string appID);

    static string Destination(string root, string relative) {
        string f = Path.GetFullPath(Path.Combine(root, relative.Replace('/', '\\')));
        if (!f.StartsWith(root + "\\", StringComparison.OrdinalIgnoreCase) && !String.Equals(f, root, StringComparison.OrdinalIgnoreCase)) {
            throw new IOException("Invalid package path.");
        }
        return f;
    }

    static bool IsCreatorAgentTarget(string target) {
        if (String.IsNullOrEmpty(target)) return false;
        return target.StartsWith(InstallBase, StringComparison.OrdinalIgnoreCase) &&
               String.Equals(Path.GetFileName(target), App + ".exe", StringComparison.OrdinalIgnoreCase);
    }

    static void Shortcuts(bool create) {
        dynamic shell = Activator.CreateInstance(Type.GetTypeFromProgID("WScript.Shell"));
        foreach (var path in Links) {
            dynamic link = shell.CreateShortcut(path);
            if (create) {
                string existing = File.Exists(path) ? (string)link.TargetPath : "";
                if (File.Exists(path) && !IsCreatorAgentTarget(existing) && existing.Length > 0) continue;
                link.TargetPath = Launcher;
                link.WorkingDirectory = InstallBase;
                link.IconLocation = Launcher + ",0";
                link.Description = "Open Creator Agent";
                link.Save();
                TrySetShortcutAppId(path);
            } else if (File.Exists(path) && IsCreatorAgentTarget((string)link.TargetPath)) {
                File.Delete(path);
            }
        }
    }

    [ComImport, Guid("00021401-0000-0000-C000-000000000046")]
    class CShellLink { }

    [ComImport, InterfaceType(ComInterfaceType.InterfaceIsIUnknown), Guid("000214F9-0000-0000-C000-000000000046")]
    interface IShellLinkW {
        void GetPath([Out, MarshalAs(UnmanagedType.LPWStr)] System.Text.StringBuilder pszFile, int cch, IntPtr pfd, int fFlags);
        void GetIDList(out IntPtr ppidl);
        void SetIDList(IntPtr pidl);
        void GetDescription([Out, MarshalAs(UnmanagedType.LPWStr)] System.Text.StringBuilder pszName, int cch);
        void SetDescription([MarshalAs(UnmanagedType.LPWStr)] string pszName);
        void GetWorkingDirectory([Out, MarshalAs(UnmanagedType.LPWStr)] System.Text.StringBuilder pszDir, int cch);
        void SetWorkingDirectory([MarshalAs(UnmanagedType.LPWStr)] string pszDir);
        void GetArguments([Out, MarshalAs(UnmanagedType.LPWStr)] System.Text.StringBuilder pszArgs, int cch);
        void SetArguments([MarshalAs(UnmanagedType.LPWStr)] string pszArgs);
        void GetHotkey(out short pwHotkey);
        void SetHotkey(short wHotkey);
        void GetShowCmd(out int piShowCmd);
        void SetShowCmd(int iShowCmd);
        void GetIconLocation([Out, MarshalAs(UnmanagedType.LPWStr)] System.Text.StringBuilder pszIconPath, int cch, out int piIcon);
        void SetIconLocation([MarshalAs(UnmanagedType.LPWStr)] string pszIconPath, int iIcon);
        void SetRelativePath([MarshalAs(UnmanagedType.LPWStr)] string pszPathRel, int dwReserved);
        void Resolve(IntPtr hwnd, int fFlags);
        void SetPath([MarshalAs(UnmanagedType.LPWStr)] string pszFile);
    }

    [ComImport, InterfaceType(ComInterfaceType.InterfaceIsIUnknown), Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99")]
    interface IPropertyStore {
        void GetCount(out uint cProps);
        void GetAt(uint iProp, out PROPERTYKEY pkey);
        void GetValue(ref PROPERTYKEY key, out PROPVARIANT pv);
        void SetValue(ref PROPERTYKEY key, ref PROPVARIANT pv);
        void Commit();
    }

    [StructLayout(LayoutKind.Sequential, Pack = 4)]
    struct PROPERTYKEY {
        public Guid fmtid;
        public uint pid;
    }

    [StructLayout(LayoutKind.Explicit)]
    struct PROPVARIANT {
        [FieldOffset(0)] public ushort vt;
        [FieldOffset(8)] public IntPtr pointerValue;
    }

    static void TrySetShortcutAppId(string path) {
        try {
            var link = (IShellLinkW)new CShellLink();
            var persist = (IPersistFile)link;
            persist.Load(path, 0);
            var store = (IPropertyStore)link;
            var key = new PROPERTYKEY {
                fmtid = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3"),
                pid = 5
            };
            var pv = new PROPVARIANT {
                vt = 31,
                pointerValue = Marshal.StringToCoTaskMemUni(AppId)
            };
            store.SetValue(ref key, ref pv);
            store.Commit();
            persist.Save(path, true);
            Marshal.FreeCoTaskMem(pv.pointerValue);
        } catch { }
    }

    static void CheckClosed() {
        try {
            using (var quit = EventWaitHandle.OpenExisting("Local\\CreatorAgent_Quit")) quit.Set();
        } catch { }
        var deadline = DateTime.UtcNow.AddSeconds(12);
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

    static long DirectorySize(string dir) {
        if (!Directory.Exists(dir)) return 0;
        return Directory.GetFiles(dir, "*", SearchOption.AllDirectories).Sum(f => new FileInfo(f).Length);
    }

    static void Hide(string dir) {
        if (!Directory.Exists(dir)) return;
        var info = new DirectoryInfo(dir);
        info.Attributes |= FileAttributes.Hidden;
    }

    static void MigrateOldLayouts() {
        if (!Directory.Exists(InstallBase)) return;
        foreach (var dir in Directory.GetDirectories(InstallBase)) {
            var name = Path.GetFileName(dir);
            if (name.StartsWith("app-", StringComparison.OrdinalIgnoreCase)) continue;
            if (System.Text.RegularExpressions.Regex.IsMatch(name, @"^\d+\.\d+\.\d+$")) {
                try { Directory.Delete(dir, true); } catch { }
            }
        }
        foreach (var file in new[] { "QUICKSTART.md", "README.md", "CREATOR-WORKFLOW-AUDIT.md", "THIRD_PARTY_NOTICES.md" }) {
            var loose = Path.Combine(InstallBase, file);
            if (File.Exists(loose)) {
                try { File.Delete(loose); } catch { }
            }
        }
    }

    static void RegisterProtocol() {
        using (var key = Registry.CurrentUser.CreateSubKey(@"Software\Classes\creatoragent")) {
            key.SetValue("", "URL:Creator Agent");
            key.SetValue("URL Protocol", "");
            using (var cmd = key.CreateSubKey(@"shell\open\command")) {
                cmd.SetValue("", "\"" + Launcher + "\" \"%1\"");
            }
        }
    }

    static void Install() {
        CheckClosed();
        Directory.CreateDirectory(InstallBase);
        var previous = File.Exists(CurrentFile) ? File.ReadAllText(CurrentFile).Trim() : "";
        previousCurrent = previous;
        var staging = PayloadRoot + ".staging";
        if (Directory.Exists(staging)) Directory.Delete(staging, true);
        Directory.CreateDirectory(staging);
        using (var stream = Assembly.GetExecutingAssembly().GetManifestResourceStream("payload"))
        using (var archive = new ZipArchive(stream, ZipArchiveMode.Read)) {
            foreach (var item in archive.Entries) {
                if (item.Name.Length == 0) continue;
                var file = Destination(staging, item.FullName);
                Directory.CreateDirectory(Path.GetDirectoryName(file));
                using (var input = item.Open())
                using (var output = File.Create(file)) input.CopyTo(output);
            }
        }
        if (!File.Exists(Path.Combine(staging, App + ".exe"))) throw new IOException("Incomplete application package.");
        if (Directory.Exists(PayloadRoot)) {
            var backup = PayloadRoot + ".rollback";
            if (Directory.Exists(backup)) Directory.Delete(backup, true);
            Directory.Move(PayloadRoot, backup);
        }
        Directory.Move(staging, PayloadRoot);
        Hide(PayloadRoot);
        File.WriteAllText(CurrentFile, Version);
        try { File.SetAttributes(CurrentFile, File.GetAttributes(CurrentFile) | FileAttributes.Hidden); } catch { }
        var rollback = Path.Combine(InstallBase, "app-" + previous);
        if (!String.IsNullOrEmpty(previous) && previous != Version && Directory.Exists(rollback)) Hide(rollback);
        foreach (var dir in Directory.GetDirectories(InstallBase, "app-*")) {
            var name = Path.GetFileName(dir);
            if (name == "app-" + Version) continue;
            if (!String.IsNullOrEmpty(previous) && name == "app-" + previous) continue;
            if (name.EndsWith(".rollback") || name.EndsWith(".staging")) continue;
            try { Directory.Delete(dir, true); } catch { }
        }
        var launcherSrc = Path.Combine(PayloadRoot, "Launcher.exe");
        if (File.Exists(launcherSrc)) File.Copy(launcherSrc, Launcher, true);
        var uninstallSrc = Path.Combine(PayloadRoot, "Uninstall.exe");
        if (File.Exists(uninstallSrc)) File.Copy(uninstallSrc, Uninstaller, true);
        var docsSrc = Path.Combine(PayloadRoot, "docs");
        var docsDst = Path.Combine(InstallBase, "docs");
        if (Directory.Exists(docsSrc)) {
            if (Directory.Exists(docsDst)) Directory.Delete(docsDst, true);
            CopyDir(docsSrc, docsDst);
        }
        MigrateOldLayouts();
        Shortcuts(true);
        RegisterProtocol();
        using (var entry = Registry.CurrentUser.CreateSubKey(Key)) {
            entry.SetValue("DisplayName", App);
            entry.SetValue("DisplayVersion", Version);
            entry.SetValue("Publisher", Publisher);
            entry.SetValue("DisplayIcon", Launcher + ",0");
            entry.SetValue("InstallLocation", InstallBase);
            entry.SetValue("UninstallString", "\"" + Uninstaller + "\"");
            entry.SetValue("QuietUninstallString", "\"" + Uninstaller + "\" /quiet");
            entry.SetValue("EstimatedSize", (int)Math.Max(1, DirectorySize(InstallBase) / 1024), RegistryValueKind.DWord);
            entry.SetValue("NoModify", 1, RegistryValueKind.DWord);
            entry.SetValue("NoRepair", 1, RegistryValueKind.DWord);
        }
    }

    static void CopyDir(string src, string dst) {
        Directory.CreateDirectory(dst);
        foreach (var file in Directory.GetFiles(src)) {
            File.Copy(file, Path.Combine(dst, Path.GetFileName(file)), true);
        }
        foreach (var dir in Directory.GetDirectories(src)) {
            CopyDir(dir, Path.Combine(dst, Path.GetFileName(dir)));
        }
    }

    static void Remove(bool deleteUserData) {
        CheckClosed();
        Shortcuts(false);
        try { Registry.CurrentUser.DeleteSubKeyTree(@"Software\Classes\creatoragent", false); } catch { }
        try { Registry.CurrentUser.DeleteSubKey(Key, false); } catch { }
        if (Directory.Exists(InstallBase)) {
            foreach (var entry in Directory.GetFileSystemEntries(InstallBase)) {
                try {
                    if (Directory.Exists(entry)) Directory.Delete(entry, true);
                    else File.Delete(entry);
                } catch { }
            }
            try { if (Directory.GetFileSystemEntries(InstallBase).Length == 0) Directory.Delete(InstallBase); } catch { }
        }
        if (deleteUserData) {
            var data = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "CreatorAgent");
            if (Directory.Exists(data)) {
                try { Directory.Delete(data, true); } catch { }
            }
        }
    }

    [STAThread]
    static int Main(string[] args) {
        SetCurrentProcessExplicitAppUserModelID(AppId);
        Application.EnableVisualStyles();
        bool quiet = Array.IndexOf(args, "/quiet") >= 0;
        bool relaunch = Array.IndexOf(args, "/relaunch") >= 0;
        try {
#if UNINSTALL
            bool deleteData = Array.IndexOf(args, "/deletedata") >= 0;
            if (Array.IndexOf(args, "/finish") < 0) {
                if (!quiet) {
                    if (MessageBox.Show("Uninstall Creator Agent? Your projects stay on this PC unless you choose to delete them next.", App, MessageBoxButtons.YesNo, MessageBoxIcon.Question) != DialogResult.Yes) return 0;
                    deleteData = MessageBox.Show("Also delete local projects, exports, and sign-ins?", App, MessageBoxButtons.YesNo, MessageBoxIcon.Question) == DialogResult.Yes;
                }
                var tmp = Path.Combine(Path.GetTempPath(), "CreatorAgent-Remove-" + Guid.NewGuid().ToString("N") + ".exe");
                File.Copy(Application.ExecutablePath, tmp);
                var finishArgs = "/finish" + (deleteData ? " /deletedata" : "") + (quiet ? " /quiet" : "");
                Process.Start(new ProcessStartInfo(tmp, finishArgs) { WorkingDirectory = Path.GetTempPath(), UseShellExecute = false });
                return 0;
            }
            System.Threading.Thread.Sleep(800);
            Remove(deleteData);
            if (!quiet) MessageBox.Show(deleteData ? "Creator Agent and its local data have been removed." : "Creator Agent has been uninstalled. Your projects remain in Local AppData.", App);
#else
            if (!quiet && MessageBox.Show("Install Creator Agent " + Version + " for this Windows account?\n\n" + InstallBase + "\n\nShortcuts stay on this folder. Older version folders are removed. Your workspace is kept.", App, MessageBoxButtons.OKCancel, MessageBoxIcon.Information) != DialogResult.OK) return 0;
            Install();
            if (!quiet || relaunch) Process.Start(new ProcessStartInfo(Launcher) { WorkingDirectory = InstallBase });
#endif
            return 0;
        } catch (Exception e) {
            try {
                var rollback = PayloadRoot + ".rollback";
                if (Directory.Exists(rollback) && !Directory.Exists(PayloadRoot)) Directory.Move(rollback, PayloadRoot);
                if (!String.IsNullOrEmpty(previousCurrent)) File.WriteAllText(CurrentFile, previousCurrent);
            } catch { }
            if (!quiet) MessageBox.Show("Close Creator Agent and try again.\n\n" + e.Message, App, MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }
}
