// Compiled only by tool/test-computer-use.ps1. No external app, input simulation,
// prompts, or user data. Exercise UI Automation against this process's own form.
using System;
using System.Linq;
using System.Threading;
using System.Windows.Forms;
using System.Diagnostics;

partial class ComputerUse {
    class Fixture : Form {
        protected override bool ShowWithoutActivation { get { return true; } }
    }
    public static int Smoke() {
        var form = new Fixture { Text = "Test fixture", ShowInTaskbar = false,
            Width = 280, Height = 176, Opacity=0.02 };
        var play = new Button { Text="Play", Top=5, Left=10 };
        var publish = new Button { Text="Publish", Top=42, Left=10 };
        var secret = new TextBox { Text="private fixture", PasswordChar='*', Left=10, Top=80 };
        form.Controls.AddRange(new Control[]{ play, publish, secret });
        var clicked = new ManualResetEvent(false);
        play.Click += (s,e)=>clicked.Set();
        int status = 1;
        var timer = new System.Windows.Forms.Timer { Interval = 12000 };
        timer.Tick += (s,e)=>form.Close();
        form.Shown += (s,e)=>{
            var target = new Window { handle = form.Handle, pid=Process.GetCurrentProcess().Id, app="fixture" };
            var worker = new Thread(()=>{
                try {
                    var controls = Read(target);
                    if (controls.Any(c=>c.name.Contains("private fixture") ||
                        (c.name=="Publish" && c.actions.Count>0))) throw new Exception("Unexpected control exposure.");
                    var button = controls.Single(c=>c.name=="Play" && c.actions.Contains("press"));
                    Apply(target, new Request {action="press",key=button.key});
                    if (!clicked.WaitOne(2500)) throw new Exception("Invoke did not reach the fixture.");
                    try {
                        Apply(target, new Request {action="press",key="stale"});
                        throw new Exception("Stale control accepted.");
                    } catch (InvalidOperationException) { }
                    Console.WriteLine("Passed: real UI Automation read, safe press, stale ref refusal and filtered fields.");
                    status = 0;
                } catch(Exception ex) { Console.Error.WriteLine(ex); }
                finally { if (!form.IsDisposed) form.BeginInvoke(new Action(form.Close)); }
            });
            worker.IsBackground=true;
            worker.SetApartmentState(ApartmentState.MTA);
            worker.Start();
        };
        timer.Start();
        Application.Run(form);
        return status;
    }
}
class TestComputerUse {
    [STAThread] public static int Main() {return ComputerUse.Smoke();}
}
