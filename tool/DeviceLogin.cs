// Give OpenClaw's official device login an interactive stdin on Windows.
// Return its progress via the parent's pipe. Never write login output to disk.
using System;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading.Tasks;

class DeviceLogin {
    [DllImport("kernel32.dll")] static extern bool AllocConsole();
    [DllImport("kernel32.dll")] static extern IntPtr GetConsoleWindow();
    [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr hwnd, int cmd);
    [DllImport("kernel32.dll")] static extern bool SetStdHandle(int kind, IntPtr value);
    [DllImport("kernel32.dll",CharSet=CharSet.Unicode)] static extern IntPtr CreateFile(string name,uint access,uint share,IntPtr security,uint disposition,uint flags,IntPtr template);
    [DllImport("kernel32.dll")] static extern bool SetHandleInformation(IntPtr handle,uint mask,uint flags);

    static int Main(string[] a) {
        if(a.Length!=2 || !Path.IsPathRooted(a[0]) || !Path.IsPathRooted(a[1])) return 2;
        if(Environment.GetEnvironmentVariable("OPENCLAW_PROFILE")!="creator-agent" ||
           String.IsNullOrEmpty(Environment.GetEnvironmentVariable("OPENCLAW_STATE_DIR")))return 3;
        var output = Console.OpenStandardOutput();
        // The launcher normally has no console. Use its own console input buffer only.
        if(AllocConsole())ShowWindow(GetConsoleWindow(),0);
        var stdin=CreateFile("CONIN$",0xc0000000,3,IntPtr.Zero,3,0,IntPtr.Zero);
        if(stdin==new IntPtr(-1) || !SetHandleInformation(stdin,1,1) || !SetStdHandle(-10,stdin))return 4;
        var info=new ProcessStartInfo(a[0],"\""+a[1]+"\" models auth login --provider openai --device-code --set-default"){
            UseShellExecute=false,RedirectStandardError=true,RedirectStandardOutput=true,
            StandardErrorEncoding=Encoding.UTF8,StandardOutputEncoding=Encoding.UTF8
        };
        using(var p=Process.Start(info)) {
            var sink=Stream.Synchronized(output);
            Task a1=p.StandardOutput.BaseStream.CopyToAsync(sink);
            Task a2=p.StandardError.BaseStream.CopyToAsync(sink);
            if(!p.WaitForExit(16*60*1000)){p.Kill();return 5;}
            Task.WaitAll(a1,a2);
            sink.Flush();
            return p.ExitCode;
        }
    }
}
