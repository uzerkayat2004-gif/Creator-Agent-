"""Launch our packaged Windows app in an isolated temp profile and capture sanitized screenshots."""
import ctypes
import os
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import time
import urllib.request
from pathlib import Path

from PIL import Image
import win32api
import win32con
import win32event
import win32gui
import win32process
import win32ui

# Without this, Windows scales our coordinates but not the ones the app receives.
ctypes.windll.user32.SetProcessDpiAwarenessContext(ctypes.c_void_p(-4))

root = Path(__file__).resolve().parents[1]
args = [a for a in sys.argv[1:] if not a.startswith('--')]
options = dict(a[2:].split('=', 1) for a in sys.argv[1:] if a.startswith('--') and '=' in a)
# --seed=<creator.sqlite> starts from sample data; --port=<n> avoids the installed app's engine.
port = int(options.get('port', 19489))
app = Path(args[0]).resolve() if args else root / 'build/desktop/Creator Agent.exe'
want_models = '--models' in sys.argv
want_projects = '--projects' in sys.argv
want_activity = '--activity' in sys.argv
want_settings = '--settings' in sys.argv

ctypes.windll.user32.SetProcessDPIAware()
# Captures come out black once the display sleeps, so keep it on for this run.
ctypes.windll.kernel32.SetThreadExecutionState(0x80000003)


def capture(hwnd: int, out_path: Path) -> None:
    l, t, r, b = win32gui.GetWindowRect(hwnd)
    width, height = r - l, b - t
    dc = win32gui.GetWindowDC(hwnd)
    src = win32ui.CreateDCFromHandle(dc)
    dst = src.CreateCompatibleDC()
    bitmap = win32ui.CreateBitmap()
    bitmap.CreateCompatibleBitmap(src, width, height)
    dst.SelectObject(bitmap)
    result = ctypes.windll.user32.PrintWindow(hwnd, dst.GetSafeHdc(), 2)
    image = Image.frombuffer(
        'RGB', (width, height), bitmap.GetBitmapBits(True), 'raw', 'BGRX', 0, 1
    )
    image.thumbnail((1200, 820))
    image.save(out_path)
    dst.DeleteDC()
    src.DeleteDC()
    win32gui.ReleaseDC(hwnd, dc)
    win32gui.DeleteObject(bitmap.GetHandle())
    print('Captured', out_path.name, 'PrintWindow=', result, f'({width}x{height})')


with tempfile.TemporaryDirectory(prefix='creator-smoke-', ignore_cleanup_errors=True) as data:
    env = dict(os.environ, LOCALAPPDATA=data, CREATOR_AGENT_INSTANCE='_smoke')
    frame_log = Path(data, 'frames.csv')
    if 'frames' in options:
        env['CREATOR_AGENT_FRAME_LOG'] = str(frame_log)
    home = Path(data, 'CreatorAgent')
    home.mkdir()
    if 'seed' in options:
        shutil.copy(options['seed'], home / 'creator.sqlite')
    env['PATH']=str(Path(os.environ['LOCALAPPDATA'],'CreatorAgent','runtime'))+os.pathsep+env['PATH']
    si = subprocess.STARTUPINFO()
    si.dwFlags |= subprocess.STARTF_USESHOWWINDOW
    si.wShowWindow = win32con.SW_SHOWNORMAL
    launched = time.time()
    proc = subprocess.Popen([str(app)], cwd=app.parent, env=env, startupinfo=si)
    windows = []

    def collect(w, _):
        if (
            win32process.GetWindowThreadProcessId(w)[1] == proc.pid
            and win32gui.GetWindowText(w) == 'Creator Agent'
            and win32gui.IsWindowVisible(w)
        ):
            windows.append(w)

    for _ in range(240):
        win32gui.EnumWindows(collect, None)
        if windows or proc.poll() is not None:
            break
        time.sleep(0.25)

    if not windows:
        print('Window did not appear. Process exit:', proc.poll())
        if proc.poll() is None:
            proc.terminate()
        sys.exit(1)

    hwnd = windows[0]
    try:
        time.sleep(4)
        if win32gui.IsIconic(hwnd):
            win32gui.ShowWindow(hwnd, win32con.SW_RESTORE)
            time.sleep(0.5)
        for _ in range(240):
            child = win32gui.GetWindow(hwnd, 5)
            if child and win32process.GetWindowThreadProcessId(child)[1] == proc.pid:
                break
            if proc.poll() is not None:
                raise RuntimeError("Launcher exited before the Flutter window opened")
            time.sleep(.25)
        else:
            raise RuntimeError("Timed out waiting for Flutter view")
        if '--offscreen' in sys.argv:
            # Keep out of the way of someone using this PC.
            win32gui.SetWindowPos(hwnd, 0, -5000, 0, 0, 0, win32con.SWP_NOSIZE | win32con.SWP_NOACTIVATE | win32con.SWP_NOZORDER)
        elif '--behind' in sys.argv:
            # Windows may stop drawing a window that is off every screen.
            win32gui.SetWindowPos(hwnd, win32con.HWND_BOTTOM, 0, 0, 0, 0, win32con.SWP_NOSIZE | win32con.SWP_NOMOVE | win32con.SWP_NOACTIVATE)
        time.sleep(3)
        dpi = ctypes.windll.user32.GetDpiForWindow(hwnd) / 96.0
        cw = win32gui.GetClientRect(child)[2]

        capture(hwnd, root / 'build/windows-smoke.png')

        def click(x, y):
            # Logical pixels; negative y counts from the bottom edge.
            height = win32gui.GetClientRect(child)[3]
            py = int(y * dpi) if y >= 0 else height + int(y * dpi)
            pos = (py << 16) + int(x * dpi)
            for msg, btn in [(512, 0), (513, 1), (514, 0)]:
                win32gui.PostMessage(child, msg, btn, pos)
            time.sleep(1.5)

        # Centre of the Chat | Projects | Activity switcher in the main pane.
        logical_w = cw / dpi
        main_left = min(420, max(300, logical_w * 0.27)) + 20
        switcher = main_left + (logical_w - main_left - 20) / 2

        def press_escape():
            win32gui.PostMessage(child, win32con.WM_KEYDOWN, 0x1B, 0)
            win32gui.PostMessage(child, win32con.WM_KEYUP, 0x1B, 0)
            time.sleep(0.8)

        if '--skip-onboarding' in sys.argv:
            press_escape()
            capture(hwnd, root / 'build/chat-smoke.png')

        # --tap=<name>:<x>:<y> clicks a place and captures the result; repeatable.
        # --tap=<name>:wait:<seconds> only waits before the capture.
        for step in [a[6:] for a in sys.argv if a.startswith('--tap=')]:
            name, x, y = step.split(':')
            if x == 'wait':
                time.sleep(float(y))
            else:
                click(float(x) if float(x) >= 0 else logical_w + float(x), float(y))
                time.sleep(2)
            capture(hwnd, root / f'build/{name}-smoke.png')

        # --page=projects|activity opens that page before any scroll timing.
        if options.get('page') in ('projects', 'activity'):
            click(switcher + (92 if options['page'] == 'activity' else 0), 42)
            time.sleep(2)
            capture(hwnd, root / f"build/{options['page']}-smoke.png")

        # --wheel-x=<logical px> scrolls a list outside the main pane, such as the project list.
        wheel_x = float(options.get('wheel-x', (main_left + logical_w) / 2))
        # Pages other than Chat open at the top, so they must be scrolled down to move.
        first = -60 if 'page' in options else 60

        def hold_pointer():
            # Flutter scrolls whatever is under the real pointer, not the posted position.
            left, top, right, bottom = win32gui.GetWindowRect(child)
            win32api.SetCursorPos((left + int(wheel_x * dpi), (top + bottom) // 2))

        def page_moves():
            # Frame times mean nothing if the page is too short to scroll.
            left, top, right, bottom = win32gui.GetWindowRect(child)
            at = (((top + bottom) // 2) << 16) | ((left + int(wheel_x * dpi)) & 0xFFFF)
            print('wheel at', at & 0xFFFF, at >> 16, 'page', (left, top, right, bottom), 'scale', dpi)
            for name, step in (('before', 0), ('after', first)):
                for _ in range(60 if step else 0):
                    win32gui.PostMessage(child, 0x020A, (step & 0xFFFF) << 16, at)
                    time.sleep(0.016)
                time.sleep(1)
                capture(hwnd, root / f'build/scroll-{name}.png')

        if '--check-scroll' in sys.argv:
            pointer = win32api.GetCursorPos()
            hold_pointer()
            try:
                page_moves()
            finally:
                win32api.SetCursorPos(pointer)

        # --frames=<seconds> times an idle spell, then a scroll through the open page.
        if 'frames' in options:
            span = float(options['frames'])
            if win32gui.IsIconic(hwnd):
                print('Window was minimized before timing; restoring it')
                win32gui.ShowWindow(hwnd, win32con.SW_SHOWNOACTIVATE)
            # Windows only lets the thread that owns the front window pass focus on.
            owner = win32process.GetWindowThreadProcessId(win32gui.GetForegroundWindow())[0]
            me = ctypes.windll.kernel32.GetCurrentThreadId()
            ctypes.windll.user32.AttachThreadInput(me, owner, True)
            try:
                win32gui.SetWindowPos(hwnd, win32con.HWND_TOPMOST, 0, 0, 0, 0, win32con.SWP_NOSIZE | win32con.SWP_NOMOVE)
                win32gui.SetForegroundWindow(hwnd)
            except win32gui.error:
                pass
            finally:
                ctypes.windll.user32.AttachThreadInput(me, owner, False)
            front = win32gui.GetForegroundWindow()
            print('In front:', front == hwnd, '' if front == hwnd else win32gui.GetClassName(front))
            for second in range(8):
                time.sleep(1)
                if win32gui.IsIconic(hwnd):
                    front = win32gui.GetForegroundWindow()
                    raise RuntimeError(f'Window was minimized again after {second + 1} s; '
                                       f'front window class: {win32gui.GetClassName(front) if front else None}')
            frame_log.write_text('')
            time.sleep(span)
            if win32gui.GetForegroundWindow() != hwnd:
                print('Another window is in front, so the sky rests')
            idle = frame_log.read_text()
            frame_log.write_text('')
            left, top, right, bottom = win32gui.GetWindowRect(child)
            at = (((top + bottom) // 2) << 16) | ((left + int(wheel_x * dpi)) & 0xFFFF)
            pointer = win32api.GetCursorPos()
            hold_pointer()
            end, tick = time.time() + span, 0
            while time.time() < end:
                step = first if (tick // 90) % 2 == 0 else -first
                win32gui.PostMessage(child, 0x020A, (step & 0xFFFF) << 16, at)
                tick += 1
                time.sleep(0.016)
            time.sleep(1)
            win32api.SetCursorPos(pointer)
            print('Still in front:', win32gui.GetForegroundWindow() == hwnd)
            if win32gui.IsIconic(hwnd):
                raise RuntimeError('Window was minimized during timing; numbers are not valid')
            for name, text in (('idle', idle), ('scroll', frame_log.read_text())):
                rows = [tuple(map(int, line.split(','))) for line in text.splitlines()]
                if not rows:
                    print(name, 'no frames')
                    continue
                pick = lambda i, q: sorted(r[i] for r in rows)[int((len(rows) - 1) * q)] / 1000
                print(f'{name}: {len(rows) / span:.0f} fps, build p50 {pick(1, .5):.1f} p95 {pick(1, .95):.1f} ms, '
                      f'raster p50 {pick(2, .5):.1f} p95 {pick(2, .95):.1f} ms, '
                      f'over 16.7 ms: {sum(max(r[1], r[2]) > 16700 for r in rows) * 100 // len(rows)}%')

        if want_projects:
            click(switcher, 42)
            capture(hwnd, root / 'build/projects-smoke.png')

        if '--studio' in sys.argv:
            click(580, 502)
            time.sleep(2)
            capture(hwnd, root / 'build/studio-smoke.png')
            click(24, 28)

        if want_activity:
            click(switcher + 92, 42)
            capture(hwnd, root / 'build/activity-smoke.png')

        if '--wait-connected' in sys.argv:
            ready = None
            while ready is None and time.time() - launched < 330:
                try:
                    with urllib.request.urlopen(f'http://127.0.0.1:{port}/readyz', timeout=5) as res:
                        ready = time.time() - launched if res.status == 200 else None
                except OSError:
                    time.sleep(1)
            print('Engine ready after:', f'{ready:.0f}s' if ready else 'never')
            click(switcher - 92, 42)
            time.sleep(25)
            capture(hwnd, root / 'build/connected-smoke.png')

        if want_settings or want_models:
            click(logical_w - 41, 38)
            capture(hwnd, root / 'build/settings-smoke.png')

        if want_models:
            click(logical_w / 2, float(options.get('models-y', 240)))
            time.sleep(6)
            capture(hwnd, root / 'build/models-smoke.png')

        log = Path(data, 'CreatorAgent', 'engine', 'engine.log')
        if log.is_file():
            (root / 'build/engine-smoke.log').write_bytes(log.read_bytes())

        db_path = Path(data, 'CreatorAgent', 'creator.sqlite')
        print('SQLite initialized:', db_path.is_file())
        if db_path.is_file():
            con = sqlite3.connect(str(db_path))
            row = con.execute('SELECT content FROM local_state WHERE id=1').fetchone()
            con.close()
            if row:
                import json
                print('Schema version:', json.loads(row[0]).get('schema'))
    finally:
        if proc.poll() is None:
            quit_event = win32event.OpenEvent(win32event.EVENT_MODIFY_STATE, False, 'Local\\CreatorAgent_Quit_smoke')
            win32event.SetEvent(quit_event)
            try:
                proc.wait(timeout=10)
            except subprocess.TimeoutExpired:
                proc.terminate()
                proc.wait(timeout=5)
        print('Exit code:', proc.returncode)
