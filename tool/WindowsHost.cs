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
[assembly: AssemblyVersion("0.17.202.2039")]
[assembly: AssemblyFileVersion("0.17.202.2039")]
[assembly: AssemblyInformationalVersion("0.17.202+2039")]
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
    [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr h, int index);
    [DllImport("user32.dll")] static extern int SetWindowLong(IntPtr h, int index, int value);
    [DllImport("user32.dll")] static extern IntPtr SetFocus(IntPtr h);
    [DllImport("user32.dll")] static extern bool SetProcessDpiAwarenessContext(IntPtr context);
    [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr window, int attr, ref int value, int size);
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    static extern int SetCurrentProcessExplicitAppUserModelID(string appID);

    [StructLayout(LayoutKind.Sequential)]
    struct FlutterMessage {
        public UIntPtr structSize;
        public IntPtr channel, message;
        public UIntPtr size;
        public IntPtr response;
    }
    delegate void MessageCallback(IntPtr messenger, IntPtr message, IntPtr data);
    [DllImport(engine)] static extern IntPtr FlutterDesktopEngineGetMessenger(IntPtr engine);
    [DllImport(engine)] static extern void FlutterDesktopMessengerSetCallback(IntPtr messenger, [MarshalAs(UnmanagedType.LPStr)] string channel, MessageCallback callback, IntPtr data);
    [DllImport(engine)] static extern void FlutterDesktopMessengerSendResponse(IntPtr messenger, IntPtr response, byte[] data, UIntPtr size);

    IntPtr controller, child;
    MessageCallback playerMessages;
    VideoSurface player;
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
    bool trayHintShown;

    public CreatorWindow(bool minimized) {
        Environment.SetEnvironmentVariable("CREATOR_BROWSER_EXIT_EVENT", browserExit);
        startMinimized = minimized;
        Text = "Creator Agent - Phase 3 Windows Closeout (de75eee)";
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
            Text = Text,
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
        // Without WS_CLIPSIBLINGS a Flutter frame paints over the video above it.
        SetWindowLong(child, -16, GetWindowLong(child, -16) | 0x04000000);
        UpdateChild();
        playerMessages = OnPlayerMessage;
        FlutterDesktopMessengerSetCallback(FlutterDesktopEngineGetMessenger(instance), "studio.creator/player", playerMessages, IntPtr.Zero);
        FlutterDesktopViewControllerForceRedraw(controller);
        if (startMinimized) {
            WindowState = FormWindowState.Minimized;
            Hide();
        }
    }

    void OnPlayerMessage(IntPtr messenger, IntPtr raw, IntPtr data) {
        var m = (FlutterMessage)Marshal.PtrToStructure(raw, typeof(FlutterMessage));
        var body = new byte[(int)m.size.ToUInt64()];
        if (body.Length > 0) Marshal.Copy(m.message, body, 0, body.Length);
        string answer;
        try { answer = RunPlayer(System.Text.Encoding.UTF8.GetString(body).Split('\t')); }
        catch (Exception e) { answer = "error " + e.Message; }
        if (m.response == IntPtr.Zero) return;
        var reply = System.Text.Encoding.UTF8.GetBytes(answer);
        FlutterDesktopMessengerSendResponse(messenger, m.response, reply, new UIntPtr((uint)reply.Length));
    }

    string RunPlayer(string[] c) {
        if (c[0] == "open") {
            ClosePlayer();
            player = new VideoSurface(Handle, c[1], () => BeginInvoke(new Action(() => { if (child != IntPtr.Zero) SetFocus(child); })));
            return "ok";
        }
        if (player == null) return "closed";
        if (c[0] == "close") { ClosePlayer(); return "ok"; }
        if (c[0] == "rect") {
            player.Place(int.Parse(c[1]), int.Parse(c[2]), int.Parse(c[3]), int.Parse(c[4]));
            return "ok";
        }
        return player.Run(c);
    }

    void ClosePlayer() {
        if (player == null) return;
        player.Close();
        player = null;
        if (child != IntPtr.Zero) SetFocus(child);
    }

    protected override void OnResize(EventArgs e) {
        base.OnResize(e);
        if (WindowState == FormWindowState.Minimized) {
            if (player != null) player.Run(new[] { "pause" });
        }
    }

    protected override void OnFormClosing(FormClosingEventArgs e) {
        if (!allowExit && e.CloseReason == CloseReason.UserClosing) {
            e.Cancel = true;
            if (player != null) player.Run(new[] { "pause" });
            Hide();
            if (!trayHintShown && tray != null) {
                trayHintShown = true;
                tray.ShowBalloonTip(4000, "Creator Agent is still running", "Double-click this icon to open it. Right-click and choose Quit to close it.", ToolTipIcon.Info);
            }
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

/// Draws a video above the Flutter view. It has its own thread, because WPF's
/// render loop would otherwise hold back Flutter's timers and frames.
sealed class VideoSurface {
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int w, int height, uint flags);
    readonly System.Windows.Threading.Dispatcher loop;
    readonly Action refocus;
    System.Windows.Interop.HwndSource window;
    System.Windows.Controls.MediaElement media;
    bool playing = true;
    // The window stays hidden, so the app's still shows, until a frame is up.
    bool opened, shown;
    int[] rect;
    double start;
    readonly System.Diagnostics.Stopwatch waited = new System.Diagnostics.Stopwatch();
    volatile string state = "0\t0\t0\t0\t0\tok\t0";

    public VideoSurface(IntPtr parent, string path, Action refocus) {
        this.refocus = refocus;
        var ready = new ManualResetEvent(false);
        System.Windows.Threading.Dispatcher made = null;
        var thread = new Thread(() => {
            made = System.Windows.Threading.Dispatcher.CurrentDispatcher;
            ready.Set();
            System.Windows.Threading.Dispatcher.Run();
        }) { IsBackground = true, Name = "Video" };
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        ready.WaitOne();
        loop = made;
        Post(() => Open(parent, path));
    }

    void Post(Action work) {
        loop.BeginInvoke(new Action(() => {
            try { work(); } catch { state = "0\t0\t0\t0\t0\tfailed\t0"; }
        }));
    }

    void Open(IntPtr parent, string path) {
        var p = new System.Windows.Interop.HwndSourceParameters("Video", 1, 1) {
            ParentWindow = parent,
            WindowStyle = 0x40000000 | 0x04000000 // child, clip siblings
        };
        window = new System.Windows.Interop.HwndSource(p);
        media = new System.Windows.Controls.MediaElement {
            LoadedBehavior = System.Windows.Controls.MediaState.Manual,
            UnloadedBehavior = System.Windows.Controls.MediaState.Manual,
            Stretch = System.Windows.Media.Stretch.Uniform,
            ScrubbingEnabled = true,
            Volume = 1
        };
        bool failed = false;
        media.MediaFailed += (s, e) => { failed = true; playing = false; Report(true); };
        media.MediaEnded += (s, e) => { playing = false; media.Pause(); Reveal(); };
        media.MediaOpened += (s, e) => {
            opened = true;
            if (start > 0) media.Position = TimeSpan.FromMilliseconds(start);
            waited.Start();
        };
        var back = new System.Windows.Controls.Grid { Background = System.Windows.Media.Brushes.Black };
        back.Children.Add(media);
        back.MouseLeftButtonUp += (s, e) => { Toggle(); refocus(); };
        window.RootVisual = back;
        media.Source = new Uri(path);
        media.Play();
        var clock = new System.Windows.Threading.DispatcherTimer { Interval = TimeSpan.FromMilliseconds(100) };
        clock.Tick += (s, e) => { if (media == null) clock.Stop(); else Report(failed); };
        clock.Start();
        // The position only moves once frames are being presented. A paused or
        // stalled video is shown after a moment so it can never stay hidden.
        var first = new System.Windows.Threading.DispatcherTimer { Interval = TimeSpan.FromMilliseconds(15) };
        first.Tick += (s, e) => {
            if (media == null || shown || failed) { first.Stop(); return; }
            if (opened && (playing && media.Position.TotalMilliseconds > start || waited.ElapsedMilliseconds > (playing ? 3000 : 1500))) Reveal();
        };
        first.Start();
    }

    void Reveal() {
        if (shown) return;
        shown = true;
        Show();
        Report(false);
    }

    // Top of the siblings, no focus change, shown only once there is a frame.
    void Show() {
        if (window == null || rect == null) return;
        SetWindowPos(window.Handle, IntPtr.Zero, rect[0], rect[1], rect[2], rect[3], (uint)(shown ? 0x0010 | 0x0040 : 0x0010));
    }

    void Report(bool failed) {
        var plain = System.Globalization.CultureInfo.InvariantCulture;
        double length = media.NaturalDuration.HasTimeSpan ? media.NaturalDuration.TimeSpan.TotalMilliseconds : 0;
        state = String.Join("\t", new[] {
            playing ? "1" : "0",
            media.Position.TotalMilliseconds.ToString("0", plain),
            length.ToString("0", plain),
            media.NaturalVideoWidth.ToString(plain),
            media.NaturalVideoHeight.ToString(plain),
            failed ? "failed" : "ok",
            shown ? "1" : "0"
        });
    }

    void Toggle() {
        if (playing) { media.Pause(); playing = false; return; }
        if (media.NaturalDuration.HasTimeSpan && media.Position >= media.NaturalDuration.TimeSpan) media.Position = TimeSpan.Zero;
        media.Play();
        playing = true;
    }

    public void Place(int x, int y, int w, int h) {
        Post(() => { rect = new[] { x, y, w, h }; Show(); });
    }

    public void Close() {
        Post(() => {
            var m = media;
            media = null;
            if (m != null) { m.Stop(); m.Close(); }
            if (window != null) window.Dispose();
        });
        loop.BeginInvokeShutdown(System.Windows.Threading.DispatcherPriority.Background);
    }

    public string Run(string[] c) {
        if (c[0] == "state") return state;
        var value = c.Length > 1 ? double.Parse(c[1], System.Globalization.CultureInfo.InvariantCulture) : 0;
        Post(() => {
            if (media == null) return;
            if (c[0] == "play") { if (!playing) Toggle(); }
            else if (c[0] == "pause") { if (playing) Toggle(); }
            else if (c[0] == "seek") {
                if (!shown) start = value;
                media.Position = TimeSpan.FromMilliseconds(value);
            }
            else if (c[0] == "volume") media.Volume = value;
            else if (c[0] == "speed") media.SpeedRatio = value;
        });
        return "ok";
    }
}
