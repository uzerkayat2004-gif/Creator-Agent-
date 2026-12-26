// Minimal x64 Windows host for Flutter 3.50.4, using the installed .NET Framework.
// Tray Open/Quit, single-instance focus, optional minimized start, AppUserModelID.
using System;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Windows.Forms;
using System.Threading;
using System.IO;
using System.Reflection;
using System.Linq;

[assembly: AssemblyTitle("Creator Agent")]
[assembly: AssemblyProduct("Creator Agent")]
[assembly: AssemblyCompany("Uzer Kayat")]
[assembly: AssemblyDescription("Creator Agent")]
[assembly: AssemblyVersion("0.14.2.0")]
[assembly: AssemblyFileVersion("0.14.2.22")]
[assembly: AssemblyInformationalVersion("0.14.2")]
[assembly: AssemblyCopyright("Copyright (C) 2026 Uzer Kayat")]

sealed class CreatorWindow : Form {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct EngineProperties {
        [MarshalAs(UnmanagedType.LPWStr)] public string assets;
        [MarshalAs(UnmanagedType.LPWStr)] public string icu;
        [MarshalAs(UnmanagedType.LPWStr)] public string aot;
        public IntPtr entry;
        public int argc;
        public IntPtr argv;
        public int gpu, thread, accessibility, impeller;
        public byte enableGpu;
    }
    const string engine = "flutter_windows.dll";
    [DllImport(engine)] static extern IntPtr FlutterDesktopEngineCreate(ref EngineProperties properties);
    [DllImport(engine)] static extern IntPtr FlutterDesktopViewControllerCreate(int width, int height, IntPtr engine);
    [DllImport(engine)] static extern IntPtr FlutterDesktopViewControllerGetView(IntPtr controller);
    [DllImport(engine)] static extern IntPtr FlutterDesktopViewGetHWND(IntPtr view);
    [DllImport(engine)] static extern void FlutterDesktopViewControllerDestroy(IntPtr controller);
    [DllImport(engine)] static extern void FlutterDesktopViewControllerForceRedraw(IntPtr controller);
    [DllImport(engine)] [return: MarshalAs(UnmanagedType.I1)]
    static extern bool FlutterDesktopViewControllerHandleTopLevelWindowProc(IntPtr c, IntPtr h, int m, IntPtr w, IntPtr l, out IntPtr result);
    [DllImport("user32.dll")] static extern IntPtr SetParent(IntPtr child, IntPtr parent);
    [DllImport("user32.dll")] static extern bool MoveWindow(IntPtr h, int left, int top, int w, int height, bool repaint);
    [DllImport("user32.dll")] static extern IntPtr SetFocus(IntPtr h);
    [DllImport("user32.dll")] static extern bool SetProcessDpiAwarenessContext(IntPtr context);
    [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr window, int attr, ref int value, int size);
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    static extern int SetCurrentProcessExplicitAppUserModelID(string appID);

    IntPtr controller, child;
    NotifyIcon tray;
    readonly bool startMinimized;
    // Lets desktop_smoke.py run a copy with its own data beside the installed app.
    static readonly string Instance = Environment.GetEnvironmentVariable("CREATOR_AGENT_INSTANCE") ?? "";
    EventWaitHandle showSignal;
    EventWaitHandle quitSignal;
    readonly string browserExit = @"Local\CreatorAgent_Browser_" + Guid.NewGuid().ToString("N");
    bool flushingBrowser;
    bool browserFlushed;
    bool allowExit;

    public CreatorWindow(bool minimized) {
        Environment.SetEnvironmentVariable("CREATOR_BROWSER_EXIT_EVENT", browserExit);
        startMinimized = minimized;
        Text = "Creator Agent";
        Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath);
        StartPosition = FormStartPosition.CenterScreen;
        BackColor = Color.FromArgb(18, 22, 34);
        MinimumSize = new Size(960, 640);
        var bounds = Screen.PrimaryScreen.WorkingArea;
        Size = new Size(Math.Min(1480, bounds.Width - 62), Math.Min(942, bounds.Height - 54));

        var menu = new ContextMenuStrip();
        menu.Items.Add("Open", null, (s, e) => RestoreFromTray());
        menu.Items.Add("Quit", null, (s, e) => { allowExit = true; Close(); });
        tray = new NotifyIcon {
            Icon = Icon,
            Text = "Creator Agent",
            ContextMenuStrip = menu,
            Visible = true
        };
        tray.DoubleClick += (s, e) => RestoreFromTray();
        showSignal = new EventWaitHandle(false, EventResetMode.AutoReset, "Local\\CreatorAgent_Show" + Instance);
        quitSignal = new EventWaitHandle(false, EventResetMode.AutoReset, "Local\\CreatorAgent_Quit" + Instance);
        var waiter = new Thread(() => {
            while (true) {
                showSignal.WaitOne();
                try { BeginInvoke(new Action(RestoreFromTray)); } catch { }
            }
        }) { IsBackground = true };
        waiter.Start();
        var quitWaiter = new Thread(() => {
            while (true) {
                quitSignal.WaitOne();
                try {
                    BeginInvoke(new Action(() => {
                        allowExit = true;
                        Close();
                    }));
                } catch { }
            }
        }) { IsBackground = true };
        quitWaiter.Start();
    }

    void RestoreFromTray() {
        Show();
        WindowState = FormWindowState.Normal;
        Activate();
        if (child != IntPtr.Zero) SetFocus(child);
    }

    protected override void OnLoad(EventArgs e) {
        base.OnLoad(e);
        int dark = 1;
        DwmSetWindowAttribute(Handle, 20, ref dark, 4);
        var dir = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "data");
        var p = new EngineProperties { assets = Path.Combine(dir, "flutter_assets"), icu = Path.Combine(dir, "icudtl.dat"), aot = Path.Combine(dir, "app.so") };
        var instance = FlutterDesktopEngineCreate(ref p);
        if (instance == IntPtr.Zero) throw new Exception("Could not initialize Flutter.");
        controller = FlutterDesktopViewControllerCreate(ClientSize.Width, ClientSize.Height, instance);
        if (controller == IntPtr.Zero) throw new Exception("Could not create the application window.");
        child = FlutterDesktopViewGetHWND(FlutterDesktopViewControllerGetView(controller));
        SetParent(child, Handle);
        UpdateChild();
        FlutterDesktopViewControllerForceRedraw(controller);
        if (startMinimized) {
            WindowState = FormWindowState.Minimized;
            Hide();
        }
    }

    protected override void OnResize(EventArgs e) {
        base.OnResize(e);
        if (WindowState == FormWindowState.Minimized) Hide();
    }

    protected override void OnFormClosing(FormClosingEventArgs e) {
        if (!allowExit && e.CloseReason == CloseReason.UserClosing) {
            e.Cancel = true;
            Hide();
            return;
        }
        // Tray Quit and app updates can destroy Flutter before Dart's async
        // disposer runs. Let the local daemon close its Chromium contexts first.
        if (allowExit && !browserFlushed) {
            if (!flushingBrowser) {
                flushingBrowser = true;
                ThreadPool.QueueUserWorkItem(_ => {
                    try {
                        using (var flush = EventWaitHandle.OpenExisting(browserExit))
                        using (var done = EventWaitHandle.OpenExisting(browserExit + "_Done")) {
                            flush.Set();
                            done.WaitOne(10000);
                        }
                    } catch (WaitHandleCannotBeOpenedException) {
                        // No browser daemon was started in this app instance.
                    } catch (UnauthorizedAccessException) { }
                    try {
                        BeginInvoke(new Action(() => { browserFlushed = true; Close(); }));
                    } catch (InvalidOperationException) { }
                });
            }
            e.Cancel = true;
            return;
        }
        if (tray != null) { tray.Visible = false; tray.Dispose(); tray = null; }
        base.OnFormClosing(e);
    }

    void UpdateChild() {
        if (child != IntPtr.Zero && WindowState != FormWindowState.Minimized)
            MoveWindow(child, 0, 0, ClientSize.Width, ClientSize.Height, true);
    }

    protected override void WndProc(ref Message m) {
        IntPtr result;
        if (m.Msg == 2 && controller != IntPtr.Zero) {
            var old = controller;
            controller = child = IntPtr.Zero;
            FlutterDesktopViewControllerDestroy(old);
        }
        if (controller != IntPtr.Zero && FlutterDesktopViewControllerHandleTopLevelWindowProc(controller, m.HWnd, m.Msg, m.WParam, m.LParam, out result)) {
            m.Result = result;
            return;
        }
        base.WndProc(ref m);
        if (m.Msg == 5) UpdateChild();
        if ((m.Msg == 7 || m.Msg == 6) && child != IntPtr.Zero && (m.Msg == 7 || m.WParam != IntPtr.Zero)) SetFocus(child);
    }

    [STAThread]
    static void Main(string[] args) {
        SetCurrentProcessExplicitAppUserModelID("UzerKayat.CreatorAgent");
        bool first;
        using (var mutex = new Mutex(true, "Local\\CreatorAgent_Desktop_v1" + Instance, out first)) {
            if (!first) {
                try {
                    using (var show = EventWaitHandle.OpenExisting("Local\\CreatorAgent_Show" + Instance)) show.Set();
                } catch {
                    MessageBox.Show("Creator Agent is already open.", "Creator Agent");
                }
                return;
            }
            SetProcessDpiAwarenessContext(new IntPtr(-4));
            Application.EnableVisualStyles();
            bool minimized = args.Any(a => String.Equals(a, "--minimized", StringComparison.OrdinalIgnoreCase));
            Application.Run(new CreatorWindow(minimized));
        }
    }
}
