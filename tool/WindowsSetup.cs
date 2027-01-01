using System;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;
using System.Net;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Windows.Forms;
using Microsoft.Win32;

[assembly: AssemblyTitle("Creator Agent Setup")]
[assembly: AssemblyProduct("Creator Agent")]
[assembly: AssemblyCompany("Uzer Kayat")]
[assembly: AssemblyDescription("Creator Agent Setup")]
[assembly: AssemblyCopyright("Copyright (C) 2026 Uzer Kayat")]
[assembly: AssemblyVersion("0.19.5.2055")]
[assembly: AssemblyFileVersion("0.19.5.2055")]
[assembly: AssemblyInformationalVersion("0.19.5+2055")]
internal static class Setup {
    const string Version = "0.19.5+2055";
    const string App = "Creator Agent";
    const string Publisher = "Uzer Kayat";
    const string AppId = "UzerKayat.CreatorAgent";
    const string Key = @"Software\Microsoft\Windows\CurrentVersion\Uninstall\CreatorAgent";
    static readonly string InstallBase = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Programs", App);
    static readonly string PayloadRoot = Path.Combine(InstallBase, "app-" + Version);
    static readonly string Launcher = Path.Combine(InstallBase, App + ".exe");
    static readonly string Uninstaller = Path.Combine(InstallBase, "Uninstall.exe");
    static readonly string CurrentFile = Path.Combine(InstallBase, "current.txt");
    static readonly string RuntimeFile = Path.Combine(InstallBase, "runtime.txt");
    static string previousCurrent = "";
    static string previousRuntime = "";
    static readonly string StagingDir = Path.Combine(InstallBase, "~new");
    static readonly string RollbackDir = Path.Combine(InstallBase, "~old");
    static readonly string RuntimeStageDir = Path.Combine(InstallBase, "~rt");
    static readonly string[] Links = {
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory), App + ".lnk"),
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Programs), App + ".lnk")
    };

    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    static extern int SetCurrentProcessExplicitAppUserModelID(string appID);

    static void EnableLongPaths() {
        try {
            AppContext.SetSwitch("Switch.System.IO.UseLegacyPathHandling", false);
            AppContext.SetSwitch("Switch.System.IO.BlockLongPaths", false);
        } catch { }
    }

    static string FullPath(string path) {
        if (String.IsNullOrEmpty(path)) return path;
        if (path.StartsWith(@"\\?\", StringComparison.Ordinal)) {
            path = path.StartsWith(@"\\?\UNC\", StringComparison.OrdinalIgnoreCase)
                ? @"\\" + path.Substring(8)
                : path.Substring(4);
        }
        return Path.GetFullPath(path);
    }

    static string LongPath(string path) {
        string full = FullPath(path);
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

    static bool IsTransientName(string name) {
        return String.Equals(name, "~new", StringComparison.OrdinalIgnoreCase)
            || String.Equals(name, "~old", StringComparison.OrdinalIgnoreCase)
            || String.Equals(name, "~rt", StringComparison.OrdinalIgnoreCase);
    }

    static void Log(string message) {
        try {
            var path = Path.Combine(Path.GetTempPath(), "CreatorAgentSetup.log");
            File.AppendAllText(path, DateTime.Now.ToString("o") + " " + message + Environment.NewLine);
        } catch { }
    }

    static string Destination(string root, string relative) {
        string rel = relative.Replace('/', '\\');
        if (rel.IndexOf(':') >= 0 || rel.StartsWith("\\", StringComparison.Ordinal)) {
            throw new IOException("Invalid package path.");
        }
        string f = FullPath(Path.Combine(root, rel));
        string r = FullPath(root);
        if (!f.StartsWith(r + "\\", StringComparison.OrdinalIgnoreCase) && !String.Equals(f, r, StringComparison.OrdinalIgnoreCase)) {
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
        if (!DirExists(dir)) return 0;
        if (IsLink(LongPath(dir))) return 0;
        long total = 0;
        foreach (var file in Directory.GetFiles(LongPath(dir))) {
            try { total += new FileInfo(file).Length; } catch { }
        }
        foreach (var sub in Directory.GetDirectories(LongPath(dir))) total += DirectorySize(sub);
        return total;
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

    static void MigrateOldLayouts() {
        if (!DirExists(InstallBase)) return;
        foreach (var dir in Directory.GetDirectories(InstallBase)) {
            var name = Path.GetFileName(dir);
            if (IsTransientName(name)) continue;
            if (name.StartsWith("app-", StringComparison.OrdinalIgnoreCase)) continue;
            if (name.StartsWith("runtime-", StringComparison.OrdinalIgnoreCase)) continue;
            if (System.Text.RegularExpressions.Regex.IsMatch(name, @"^\d+\.\d+\.\d+$")) {
                try { DeleteTree(dir); } catch { }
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
        using (var aumid = Registry.CurrentUser.CreateSubKey(@"Software\Classes\AppUserModelId\" + AppId)) {
            aumid.SetValue("DisplayName", App);
            aumid.SetValue("IconUri", Launcher);
        }
    }

    static string ShortHash(string hash) {
        hash = (hash ?? "").Trim().ToLowerInvariant();
        return hash.Length <= 12 ? hash : hash.Substring(0, 12);
    }

    static string ReadManifestValue(string json, string key) {
        if (String.IsNullOrEmpty(json)) return "";
        var marker = "\"" + key + "\"";
        var at = json.IndexOf(marker, StringComparison.OrdinalIgnoreCase);
        if (at < 0) return "";
        var colon = json.IndexOf(':', at);
        if (colon < 0) return "";
        var i = colon + 1;
        while (i < json.Length && Char.IsWhiteSpace(json[i])) i++;
        if (i < json.Length && json[i] == '"') {
            var end = json.IndexOf('"', i + 1);
            return end < 0 ? "" : json.Substring(i + 1, end - i - 1);
        }
        var stop = i;
        while (stop < json.Length && json[stop] != ',' && json[stop] != '}' && json[stop] != '\n') stop++;
        return json.Substring(i, stop - i).Trim();
    }

    static string ReadResourceText(string name) {
        using (var stream = Assembly.GetExecutingAssembly().GetManifestResourceStream(name)) {
            if (stream == null) return "";
            using (var reader = new StreamReader(stream, Encoding.UTF8)) return reader.ReadToEnd();
        }
    }

    static void ExtractArchive(Stream stream, string dest) {
        using (var archive = new ZipArchive(stream, ZipArchiveMode.Read)) {
            foreach (var item in archive.Entries) {
                if (item.Name.Length == 0) continue;
                var file = Destination(dest, item.FullName);
                Directory.CreateDirectory(LongPath(Path.GetDirectoryName(file)));
                using (var input = item.Open())
                using (var output = File.Create(LongPath(file))) input.CopyTo(output);
            }
        }
    }

    static string Sha256File(string path) {
        using (var sha = SHA256.Create())
        using (var stream = File.OpenRead(LongPath(path))) {
            return BitConverter.ToString(sha.ComputeHash(stream)).Replace("-", "").ToLowerInvariant();
        }
    }

    static void DownloadFile(string url, string dest) {
        ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12;
        Log("Download " + url);
        using (var client = new WebClient()) {
            client.Headers.Add("User-Agent", "CreatorAgentSetup/" + Version);
            client.DownloadFile(url, dest);
        }
    }

    static string ReadRuntimeRef(string appDir) {
        var path = Path.Combine(appDir, "data", "runtime-ref.json");
        if (!FileExists(path)) return "";
        return ReadManifestValue(File.ReadAllText(path), "hash");
    }

    static void EnsureRuntime(string hash, string runtimeUrl, string runtimeSha) {
        var runtimeDir = Path.Combine(InstallBase, "runtime-" + ShortHash(hash));
        if (DirExists(runtimeDir) && FileExists(Path.Combine(runtimeDir, "python", "python.exe"))) {
            Log("Runtime " + ShortHash(hash) + " already installed.");
            return;
        }
        if (DirExists(RuntimeStageDir)) DeleteTree(RuntimeStageDir);
        Directory.CreateDirectory(LongPath(RuntimeStageDir));
        var embedded = Assembly.GetExecutingAssembly().GetManifestResourceStream("runtime");
        if (embedded != null) {
            using (embedded) ExtractArchive(embedded, RuntimeStageDir);
        } else {
            var sibling = Path.Combine(Path.GetDirectoryName(Application.ExecutablePath), "Creator-Agent-Runtime-" + ShortHash(hash) + ".zip");
            var zip = Path.Combine(Path.GetTempPath(), "Creator-Agent-Runtime-" + ShortHash(hash) + ".zip");
            var deleteZip = false;
            if (FileExists(sibling)) {
                zip = sibling;
            } else {
                if (String.IsNullOrEmpty(runtimeUrl)) throw new IOException("This installer needs the runtime component URL.");
                DownloadFile(runtimeUrl, zip);
                deleteZip = true;
            }
            if (!String.IsNullOrEmpty(runtimeSha) && Sha256File(zip) != runtimeSha.Trim().ToLowerInvariant()) {
                throw new IOException("The runtime component did not match the published SHA-256.");
            }
            using (var stream = File.OpenRead(LongPath(zip))) ExtractArchive(stream, RuntimeStageDir);
            if (deleteZip) { try { File.Delete(zip); } catch { } }
        }
        if (!FileExists(Path.Combine(RuntimeStageDir, "python", "python.exe"))) {
            throw new IOException("Incomplete runtime package.");
        }
        if (DirExists(runtimeDir)) DeleteTree(runtimeDir);
        Directory.Move(RuntimeStageDir, runtimeDir);
        Hide(runtimeDir);
    }

    static void Install() {
        CheckClosed();
        Directory.CreateDirectory(InstallBase);
        var previous = FileExists(CurrentFile) ? File.ReadAllText(CurrentFile).Trim() : "";
        previousCurrent = previous;
        previousRuntime = FileExists(RuntimeFile) ? File.ReadAllText(RuntimeFile).Trim() : "";
        Log("Install " + Version + " starting. Previous=" + previous);
        if (DirExists(RollbackDir) && !DirExists(PayloadRoot)) Directory.Move(RollbackDir, PayloadRoot);
        if (DirExists(StagingDir)) DeleteTree(StagingDir);
        Directory.CreateDirectory(LongPath(StagingDir));
        using (var stream = Assembly.GetExecutingAssembly().GetManifestResourceStream("payload")) {
            if (stream == null) throw new IOException("Installer payload is missing.");
            ExtractArchive(stream, StagingDir);
        }
        if (!FileExists(Path.Combine(StagingDir, App + ".exe"))) throw new IOException("Incomplete application package.");
        var manifest = ReadResourceText("manifest");
        var runtimeHash = ReadRuntimeRef(StagingDir);
        if (String.IsNullOrEmpty(runtimeHash)) runtimeHash = ReadManifestValue(manifest, "hash");
        if (String.IsNullOrEmpty(runtimeHash)) throw new IOException("Installer is missing the runtime hash.");
        var runtimeUrl = ReadManifestValue(manifest, "url");
        var runtimeSha = ReadManifestValue(manifest, "sha256");
        EnsureRuntime(runtimeHash, runtimeUrl, runtimeSha);
        if (DirExists(PayloadRoot)) {
            if (DirExists(RollbackDir)) DeleteTree(RollbackDir);
            Directory.Move(PayloadRoot, RollbackDir);
        }
        Directory.Move(StagingDir, PayloadRoot);
        Hide(PayloadRoot);
        WriteHiddenFile(CurrentFile, Version);
        WriteHiddenFile(RuntimeFile, runtimeHash.Trim().ToLowerInvariant());
        var previousPayload = Path.Combine(InstallBase, "app-" + previous);
        if (!String.IsNullOrEmpty(previous) && previous != Version && DirExists(previousPayload)) Hide(previousPayload);
        foreach (var dir in Directory.GetDirectories(InstallBase)) {
            var name = Path.GetFileName(dir);
            if (IsTransientName(name)) continue;
            if (name.StartsWith("runtime-", StringComparison.OrdinalIgnoreCase)) {
                var keepRuntime = "runtime-" + ShortHash(runtimeHash);
                if (!String.Equals(name, keepRuntime, StringComparison.OrdinalIgnoreCase)) {
                    try { DeleteTree(dir); } catch { }
                }
                continue;
            }
            if (!name.StartsWith("app-", StringComparison.OrdinalIgnoreCase)) continue;
            if (name == "app-" + Version) continue;
            if (!String.IsNullOrEmpty(previous) && name == "app-" + previous) continue;
            if (name.EndsWith(".rollback") || name.EndsWith(".staging")) {
                try { DeleteTree(dir); } catch { }
                continue;
            }
            try { DeleteTree(dir); } catch { }
        }
        if (DirExists(RollbackDir)) DeleteTree(RollbackDir);
        var launcherSrc = Path.Combine(PayloadRoot, "Launcher.exe");
        if (FileExists(launcherSrc)) File.Copy(LongPath(launcherSrc), Launcher, true);
        var uninstallSrc = Path.Combine(PayloadRoot, "Uninstall.exe");
        if (FileExists(uninstallSrc)) File.Copy(LongPath(uninstallSrc), Uninstaller, true);
        var uninstallConfig = Path.Combine(PayloadRoot, "Uninstall.exe.config");
        if (FileExists(uninstallConfig)) File.Copy(LongPath(uninstallConfig), Uninstaller + ".config", true);
        var docsSrc = Path.Combine(PayloadRoot, "docs");
        var docsDst = Path.Combine(InstallBase, "docs");
        if (DirExists(docsSrc)) {
            if (DirExists(docsDst)) DeleteTree(docsDst);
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
        Directory.CreateDirectory(LongPath(dst));
        foreach (var file in Directory.GetFiles(LongPath(src))) {
            File.Copy(file, LongPath(Path.Combine(dst, Path.GetFileName(file))), true);
        }
        foreach (var dir in Directory.GetDirectories(LongPath(src))) {
            CopyDir(dir, Path.Combine(dst, Path.GetFileName(dir.TrimEnd('\\'))));
        }
    }

    static void Remove(bool deleteUserData) {
        CheckClosed();
        Shortcuts(false);
        try { Registry.CurrentUser.DeleteSubKeyTree(@"Software\Classes\creatoragent", false); } catch { }
        try { Registry.CurrentUser.DeleteSubKey(Key, false); } catch { }
        if (DirExists(InstallBase)) {
            foreach (var entry in Directory.GetFileSystemEntries(InstallBase)) {
                try {
                    if (DirExists(entry)) DeleteTree(entry);
                    else File.Delete(LongPath(entry));
                } catch (Exception e) { Log("Uninstall skip " + entry + ": " + e.Message); }
            }
            try { if (Directory.GetFileSystemEntries(InstallBase).Length == 0) Directory.Delete(InstallBase); } catch { }
        }
        if (deleteUserData) {
            var data = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "CreatorAgent");
            if (DirExists(data)) {
                try { DeleteTree(data); } catch (Exception e) { Log("User data delete: " + e.Message); }
            }
        }
    }

    [STAThread]
    static int Main(string[] args) {
        EnableLongPaths();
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
            Log("Install " + Version + " succeeded.");
            if (!quiet || relaunch) Process.Start(new ProcessStartInfo(Launcher) { WorkingDirectory = InstallBase });
#endif
            return 0;
        } catch (Exception e) {
            Log("FAILED: " + e.Message);
            Log(e.ToString());
            try {
                if (DirExists(RollbackDir) && !DirExists(PayloadRoot)) Directory.Move(RollbackDir, PayloadRoot);
                if (DirExists(StagingDir)) DeleteTree(StagingDir);
                if (DirExists(RuntimeStageDir)) DeleteTree(RuntimeStageDir);
                if (!String.IsNullOrEmpty(previousCurrent)) WriteHiddenFile(CurrentFile, previousCurrent);
                if (!String.IsNullOrEmpty(previousRuntime)) WriteHiddenFile(RuntimeFile, previousRuntime);
            } catch (Exception rollbackError) { Log("Rollback failed: " + rollbackError.Message); }
            if (!quiet) MessageBox.Show("Close Creator Agent and try again.\n\n" + e.Message, App, MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }
}
