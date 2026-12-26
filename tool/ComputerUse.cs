// One interactive Windows request per process. No raw mouse, keys or shell.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Web.Script.Serialization;
using System.Windows.Automation;
using System.Windows.Forms;
using UI = System.Windows.Automation.AutomationElement;

partial class ComputerUse {
    static readonly JavaScriptSerializer Json = new JavaScriptSerializer();
    static readonly string[] Apps = { "notepad", "mspaint", "photos", "microsoft.photos",
        "vlc", "obs64", "audacity", "shotcut", "clipchamp", "kdenlive" };
    static readonly string[] SafeButtons = { "play", "pause", "play/pause", "mute", "unmute",
        "zoom in", "zoom out", "fit to window", "actual size", "next frame", "previous frame",
        "frame step", "skip forward", "skip backward", "loop", "rewind", "fast forward" };
    delegate bool Callback(IntPtr window, IntPtr data);
    [DllImport("user32.dll")] static extern bool EnumWindows(Callback callback, IntPtr data);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr window);
    [DllImport("user32.dll")] static extern bool IsIconic(IntPtr window);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr window, out int process);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetWindowText(IntPtr window, StringBuilder text, int length);

    public class Request {
        public string owner { get; set; }
        public string operation { get; set; }
        public string target { get; set; }
        public string key { get; set; }
        public string action { get; set; }
        public string text { get; set; }
    }
    class Window {
        public IntPtr handle;
        public int pid;
        public string id, app, title;
        public override string ToString() { return app + "  ·  " + title; }
    }
    class Item {
        public UI element;
        public string key, name, type;
        public List<string> actions = new List<string>();
        public override string ToString() {
            return type + "   " + name + (actions.Count > 0 ? "   [" + String.Join(", ", actions) + "]" : "");
        }
    }

    static Window Identify(IntPtr hwnd) {
        if (!IsWindowVisible(hwnd) || IsIconic(hwnd)) return null;
        int pid;
        GetWindowThreadProcessId(hwnd, out pid);
        using (var proc = Process.GetProcessById(pid)) {
            var app = proc.ProcessName.ToLowerInvariant();
            if (!Apps.Contains(app)) return null;
            var title = new StringBuilder(256);
            if (GetWindowText(hwnd, title, title.Capacity) == 0) return null;
            return new Window { handle = hwnd, pid = pid, app = app, title = title.ToString(),
                id = hwnd.ToInt64() + ":" + pid + ":" + proc.StartTime.ToUniversalTime().Ticks + ":" + title };
        }
    }
    static List<Window> Windows() {
        var result = new List<Window>();
        EnumWindows((hwnd, _) => {
            try {
                var win = Identify(hwnd);
                if (win != null) result.Add(win);
            } catch (Exception) { /* ignore inaccessible or closed windows */ }
            return true;
        }, IntPtr.Zero);
        return result;
    }

    static bool Has(UI el, AutomationPattern pattern) {
        object value;
        return el.TryGetCurrentPattern(pattern, out value);
    }
    static List<Item> Read(Window win) {
        var root = UI.FromHandle(win.handle);
        if (root.Current.ProcessId != win.pid || !root.Current.IsEnabled ||
            root.Current.IsPassword || root.Current.IsOffscreen) throw new InvalidOperationException();
        var queue = new Queue<UI>();
        queue.Enqueue(root);
        var walk = TreeWalker.ControlViewWalker;
        var items = new List<Item>();
        int remaining = 240;
        while (queue.Count > 0 && items.Count < 65) {
            var el = queue.Dequeue();
            var current = el.Current;
            if (current.ProcessId != win.pid || current.IsPassword || current.IsOffscreen) continue;
            var kind = current.ControlType;
            bool editable = kind == ControlType.Edit || kind == ControlType.Document;
            if (!editable && remaining > 0) {
                for (var child = walk.GetFirstChild(el); child != null && remaining > 0; child = walk.GetNextSibling(child)) {
                    remaining--;
                    queue.Enqueue(child);
                }
            }
            if (el == root || !current.IsEnabled) continue;
            string label = editable ? "Text area" : Regex.Replace(current.Name ?? "", @"\s+", " ").Trim();
            if (label.Length == 0 || label.Length > 100) continue;
            string type = kind.ProgrammaticName.Replace("ControlType.", "");
            var item = new Item { element = el, name = label, type = type,
                key = String.Join(".", el.GetRuntimeId()) + "|" + type + "|" + label };
            if (kind == ControlType.Button && SafeButtons.Contains(label.ToLowerInvariant()) && Has(el, InvokePattern.Pattern))
                item.actions.Add("press");
            if (kind == ControlType.TabItem && Has(el, SelectionItemPattern.Pattern))
                item.actions.Add("select");
            object pattern;
            if (el.TryGetCurrentPattern(ScrollPattern.Pattern, out pattern) && ((ScrollPattern)pattern).Current.VerticallyScrollable)
                item.actions.AddRange(new []{"scrollUp","scrollDown"});
            if (editable && win.app == "notepad" && el.TryGetCurrentPattern(ValuePattern.Pattern, out pattern)) {
                var value = ((ValuePattern)pattern).Current;
                if (!value.IsReadOnly && String.IsNullOrEmpty(value.Value)) item.actions.Add("fillEmpty");
            }
            if (item.actions.Count != 0 || kind == ControlType.Text || kind == ControlType.Button ||
                    kind == ControlType.MenuItem || kind == ControlType.CheckBox || editable) items.Add(item);
        }
        return items;
    }

    // The user sees exactly which labels would be sent to the selected model.
    static int Ask(string title, string message, IEnumerable<string> rows, string accept, bool choose) {
        using (var dialog = new Form { Text = "Creator Agent  •  " + title, Width=660, Height=470,
                StartPosition=FormStartPosition.CenterScreen, TopMost=true, MinimizeBox=false, MaximizeBox=false })
        using (var timer = new Timer { Interval=45000 }) {
            var header = new Label { Text=message, Dock=DockStyle.Top, Height=85, Padding=new Padding(12), UseMnemonic=false };
            var list = new ListBox { Dock=DockStyle.Fill, HorizontalScrollbar=true, IntegralHeight=false };
            foreach (var line in rows) list.Items.Add(line);
            var buttons = new FlowLayoutPanel { Dock=DockStyle.Bottom, Height=50, FlowDirection=FlowDirection.RightToLeft, Padding=new Padding(8) };
            var cancel = new Button { Text="Cancel", DialogResult=DialogResult.Cancel, AutoSize=true };
            var ok = new Button { Text=accept, DialogResult=DialogResult.OK, AutoSize=true, Enabled=!choose };
            list.SelectedIndexChanged += (s,e) => ok.Enabled = !choose || list.SelectedIndex >= 0;
            buttons.Controls.Add(cancel);
            buttons.Controls.Add(ok);
            dialog.Controls.Add(list);
            dialog.Controls.Add(header);
            dialog.Controls.Add(buttons);
            dialog.CancelButton = cancel;
            dialog.Shown += (s,e) => cancel.Focus();
            timer.Tick += (s,e) => dialog.Close();
            timer.Start();
            return dialog.ShowDialog() == DialogResult.OK ? (choose ? list.SelectedIndex : 0) : -1;
        }
    }
    static object Fail(string reason) { return new { ok=false, error=reason, stop=true }; }
    static object Run(Request r) {
        var windows = Windows();
        if (r.operation == "observe") {
            if (windows.Count == 0) return Fail("Open a supported, non-minimized Windows app such as Notepad, Paint, VLC or OBS first.");
            var index = Ask("Choose an app", r.owner + "\nSelect one visible app to inspect locally. Review the labels before sharing. Cancel to deny.",
                windows.Select(w=>w.ToString()), "Preview controls", true);
            if (index < 0) return Fail("Window access declined or expired.");
            var win = windows[index];
            if (Identify(win.handle).id != win.id) return Fail("The window changed. Inspect again.");
            var items = Read(win);
            if (items.Count == 0) return Fail("This window exposes no supported controls.");
            if (Ask("Review before sharing", r.owner + "\nShare these labels and control types from " + win.app +
                    " with your selected AI model? They can contain private information. No screenshot or typing history is sent.",
                    items.Select(i=>i.ToString()), "Share once", false) < 0) return Fail("Sharing declined or expired.");
            return new { ok=true, app=win.app, target=win.id, controls=items.Select(i=>new {key=i.key,name=i.name,type=i.type,actions=i.actions}).ToArray() };
        }
        if (r.operation != "act") return Fail("Unknown computer tool.");
        var target = windows.SingleOrDefault(w=>w.id == r.target);
        if (target == null) return Fail("The window changed. Inspect again.");
        var item = Read(target).SingleOrDefault(i=>i.key == r.key && i.actions.Contains(r.action));
        if (item == null) return Fail("The control changed. Inspect again.");
        if (r.action == "fillEmpty" && (String.IsNullOrWhiteSpace(r.text) || r.text.Length > 1000)) return Fail("Invalid text.");
        var review = new List<string> { target.ToString(), "Action: " + r.action, "Control: " + item };
        if (r.action == "fillEmpty") review.AddRange(r.text.Replace("\r","").Split('\n'));
        if (Ask("Allow one action?", r.owner + "\nCheck the exact target and action below. Cancel if anything looks wrong.", review, "Allow once", false) < 0)
            return Fail("Action declined or expired.");
        if (Identify(target.handle).id != target.id) return Fail("The window changed. Inspect again.");
        return Apply(target, r);
    }

    static object Apply(Window target, Request r) {
        var control = Read(target).Single(i=>i.key == r.key && i.actions.Contains(r.action)).element;
        switch (r.action) {
            case "press": ((InvokePattern)control.GetCurrentPattern(InvokePattern.Pattern)).Invoke(); break;
            case "select": ((SelectionItemPattern)control.GetCurrentPattern(SelectionItemPattern.Pattern)).Select(); break;
            case "scrollUp": case "scrollDown":
                ((ScrollPattern)control.GetCurrentPattern(ScrollPattern.Pattern)).Scroll(ScrollAmount.NoAmount,
                    r.action == "scrollUp" ? ScrollAmount.LargeDecrement : ScrollAmount.LargeIncrement); break;
            case "fillEmpty":
                var field = (ValuePattern)control.GetCurrentPattern(ValuePattern.Pattern);
                if (target.app != "notepad" || !String.IsNullOrEmpty(field.Current.Value)) return Fail("Text area is no longer empty.");
                field.SetValue(r.text);
                break;
            default: return Fail("Unsupported action.");
        }
        return new {ok=true, requested=r.action, verified=false, note="Action requested. Observe the window again to verify its effect."};
    }

    [STAThread]
    static void Main() {
        Console.InputEncoding = new UTF8Encoding(false);
        Console.OutputEncoding = new UTF8Encoding(false);
        Application.EnableVisualStyles();
        try { Console.WriteLine(Json.Serialize(Run(Json.Deserialize<Request>(Console.In.ReadToEnd())))); }
        catch { Console.WriteLine(Json.Serialize(new {ok=false, stop=true, outcomeUnknown=true, error="Window unavailable or changed. Check its state before trying again."})); }
    }
}
