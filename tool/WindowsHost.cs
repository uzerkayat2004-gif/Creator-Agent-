// Minimal x64 Windows host for Flutter 3.50.4, using the installed .NET Framework.
// Includes a clean System Tray icon so minimizing keeps the Gateway warm for instant
// reopen while "Quit Creator Agent" shuts down the app and its owned Gateway cleanly.
using System;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Windows.Forms;
using System.Threading;
using System.IO;
using System.Reflection;

[assembly:AssemblyTitle("Creator Agent")]
[assembly:AssemblyProduct("Creator Agent")]
[assembly:AssemblyVersion("0.13.4.0")]
[assembly:AssemblyFileVersion("0.13.4.18")]
[assembly:AssemblyInformationalVersion("0.13.4")]

sealed class CreatorWindow : Form {
    [StructLayout(LayoutKind.Sequential,CharSet=CharSet.Unicode)]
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
    [DllImport(engine)] static extern IntPtr FlutterDesktopViewControllerCreate(int width,int height,IntPtr engine);
    [DllImport(engine)] static extern IntPtr FlutterDesktopViewControllerGetView(IntPtr controller);
    [DllImport(engine)] static extern IntPtr FlutterDesktopViewGetHWND(IntPtr view);
    [DllImport(engine)] static extern void FlutterDesktopViewControllerDestroy(IntPtr controller);
    [DllImport(engine)] static extern void FlutterDesktopViewControllerForceRedraw(IntPtr controller);
    [DllImport(engine)] [return:MarshalAs(UnmanagedType.I1)]
    static extern bool FlutterDesktopViewControllerHandleTopLevelWindowProc(IntPtr c,IntPtr h,int m,IntPtr w,IntPtr l,out IntPtr result);
    [DllImport("user32.dll")] static extern IntPtr SetParent(IntPtr child, IntPtr parent);
    [DllImport("user32.dll")] static extern bool MoveWindow(IntPtr h,int left,int top,int w,int height,bool repaint);
    [DllImport("user32.dll")] static extern IntPtr SetFocus(IntPtr h);
    [DllImport("user32.dll")] static extern bool SetProcessDpiAwarenessContext(IntPtr context);
    [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr window, int attr, ref int value, int size);

    IntPtr controller, child;
    NotifyIcon tray;

    CreatorWindow(){
        Text = "Creator Agent";
        Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath);
        StartPosition = FormStartPosition.CenterScreen;
        BackColor = Color.FromArgb(18,22,34);
        MinimumSize = new Size(440,540);
        var bounds = Screen.PrimaryScreen.WorkingArea;
        Size = new Size(Math.Min(1480,bounds.Width-62),Math.Min(942,bounds.Height-54));

        var menu = new ContextMenuStrip();
        menu.Items.Add("Open Creator Agent", null, (s, e) => RestoreFromTray());
        menu.Items.Add("Quit (stops Gateway)", null, (s, e) => Close());
        tray = new NotifyIcon {
            Icon = Icon,
            Text = "Creator Agent · OpenClaw Gateway",
            ContextMenuStrip = menu,
            Visible = true
        };
        tray.DoubleClick += (s, e) => RestoreFromTray();
    }

    void RestoreFromTray() {
        Show();
        WindowState = FormWindowState.Normal;
        Activate();
        if (child != IntPtr.Zero) SetFocus(child);
    }

    protected override void OnLoad(EventArgs e){
        base.OnLoad(e);
        int dark = 1;
        DwmSetWindowAttribute(Handle, 20, ref dark, 4);
        var dir=Path.Combine(AppDomain.CurrentDomain.BaseDirectory,"data");
        var p=new EngineProperties{assets=Path.Combine(dir,"flutter_assets"),icu=Path.Combine(dir,"icudtl.dat"),aot=Path.Combine(dir,"app.so")};
        var instance=FlutterDesktopEngineCreate(ref p);
        if(instance==IntPtr.Zero)throw new Exception("Could not initialize Flutter.");
        controller=FlutterDesktopViewControllerCreate(ClientSize.Width, ClientSize.Height,instance);
        if(controller==IntPtr.Zero)throw new Exception("Could not create the application window.");
        child=FlutterDesktopViewGetHWND(FlutterDesktopViewControllerGetView(controller));
        SetParent(child, Handle);
        UpdateChild();
        FlutterDesktopViewControllerForceRedraw(controller);
    }

    protected override void OnFormClosing(FormClosingEventArgs e) {
        // Closing via X exits cleanly (so smoke tests and Windows shutdown never hang);
        // minimizing can hide to tray for instant reopen.
        if (tray != null) { tray.Visible = false; tray.Dispose(); tray = null; }
        base.OnFormClosing(e);
    }

    void UpdateChild(){
        if(child!=IntPtr.Zero && WindowState!=FormWindowState.Minimized)
            MoveWindow(child,0,0,ClientSize.Width,ClientSize.Height,true);
    }

    protected override void WndProc(ref Message m){
        IntPtr result;
        if(m.Msg==2 && controller!=IntPtr.Zero){
            var old=controller;
            controller=child=IntPtr.Zero;
            FlutterDesktopViewControllerDestroy(old);
        }
        if(controller!=IntPtr.Zero && FlutterDesktopViewControllerHandleTopLevelWindowProc(controller,m.HWnd,m.Msg,m.WParam,m.LParam,out result)){
            m.Result=result;
            return;
        }
        base.WndProc(ref m);
        if(m.Msg==5)UpdateChild();
        if((m.Msg==7||m.Msg==6)&&child!=IntPtr.Zero && (m.Msg==7||m.WParam!=IntPtr.Zero))SetFocus(child);
    }

    [STAThread] static void Main(){
        bool first;
        using (var mutex=new Mutex(true,"Local\\CreatorAgent_Desktop_v1",out first)){
            if(!first){MessageBox.Show("Creator Agent is already open.","Creator Agent");return;}
            SetProcessDpiAwarenessContext(new IntPtr(-4));
            Application.EnableVisualStyles();
            Application.Run(new CreatorWindow());
        }
    }
}
