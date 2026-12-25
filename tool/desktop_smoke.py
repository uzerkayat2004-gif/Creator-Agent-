"""Launch our packaged Windows app in an isolated temp profile and capture sanitized screenshots."""
import ctypes
import os
import sqlite3
import subprocess
import sys
import tempfile
import time
from pathlib import Path

from PIL import Image
import win32con
import win32gui
import win32process
import win32ui

root = Path(__file__).resolve().parents[1]
args = [a for a in sys.argv[1:] if not a.startswith('--')]
app = Path(args[0]).resolve() if args else root / 'build/desktop/Creator Agent.exe'
want_models = '--models' in sys.argv
want_projects = '--projects' in sys.argv
want_activity = '--activity' in sys.argv
want_settings = '--settings' in sys.argv
want_day = '--day' in sys.argv

ctypes.windll.user32.SetProcessDPIAware()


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
    env = dict(os.environ, LOCALAPPDATA=data)
    env['PATH']=str(Path(os.environ['LOCALAPPDATA'],'CreatorAgent','runtime'))+os.pathsep+env['PATH']
    si = subprocess.STARTUPINFO()
    si.dwFlags |= subprocess.STARTF_USESHOWWINDOW
    si.wShowWindow = win32con.SW_SHOWNORMAL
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
        time.sleep(3)
        dpi = ctypes.windll.user32.GetDpiForWindow(hwnd) / 96.0
        cw = win32gui.GetClientRect(child)[2]

        capture(hwnd, root / 'build/windows-smoke.png')

        if want_day:
            # Click Day/Night theme toggle icon (left of Search and Avatar).
            pos = (int(42 * dpi) << 16) + int(cw - 115 * dpi)
            for msg, btn in [(512, 0), (513, 1), (514, 0)]:
                win32gui.PostMessage(child, msg, btn, pos)
            time.sleep(1.0)
            capture(hwnd, root / 'build/day-smoke.png')
            # Toggle back to Night for remaining shots.
            for msg, btn in [(512, 0), (513, 1), (514, 0)]:
                win32gui.PostMessage(child, msg, btn, pos)
            time.sleep(0.8)

        if want_projects:
            # Click exact center of right main pane -> "Projects" pill (middle of Chat | Projects | Activity).
            logical_w = cw / dpi
            sidebar_w = min(364.0, max(268.0, logical_w * 0.26))
            main_left = 20.0 + sidebar_w + 22.0
            main_w = logical_w - main_left - 20.0
            cx = int((main_left + main_w / 2.0) * dpi)
            pos = (int(42 * dpi) << 16) + cx
            for msg, btn in [(512, 0), (513, 1), (514, 0)]:
                win32gui.PostMessage(child, msg, btn, pos)
            time.sleep(1.5)
            capture(hwnd, root / 'build/projects-smoke.png')

        if want_activity:
            # Click right pill ("Activity") of Chat | Projects | Activity (~+92 logical px from center).
            logical_w = cw / dpi
            sidebar_w = min(364.0, max(268.0, logical_w * 0.26))
            main_left = 20.0 + sidebar_w + 22.0
            main_w = logical_w - main_left - 20.0
            cx = int((main_left + main_w / 2.0 + 92.0) * dpi)
            pos = (int(42 * dpi) << 16) + cx
            for msg, btn in [(512, 0), (513, 1), (514, 0)]:
                win32gui.PostMessage(child, msg, btn, pos)
            time.sleep(1.5)
            capture(hwnd, root / 'build/activity-smoke.png')

        if '--wait-connected' in sys.argv:
            # Wait for the real app-owned isolated OpenClaw Gateway to finish cold-starting.
            print('Waiting 36s for live isolated OpenClaw Gateway startup...')
            time.sleep(36)
            capture(hwnd, root / 'build/connected-smoke.png')

        if '--manager' in sys.argv:
            def click_view(x, y):
                pos = (int(y * dpi) << 16) + int(x * dpi)
                for msg, btn in [(512, 0), (513, 1), (514, 0)]:
                    win32gui.PostMessage(child, msg, btn, pos)
                time.sleep(1.25)
            click_view(124, 242)
            capture(hwnd, root / 'build/checkins-smoke.png')
            click_view(13, 14)
            click_view((cw/dpi)*.64, win32gui.GetClientRect(child)[3]/dpi-35)
            capture(hwnd, root / 'build/recall-smoke.png')

        if want_models:
            # Click Gateway/Models status pill near top-right (left of Sky toggle, Search, and Avatar).
            pos = (int(42 * dpi) << 16) + int(cw - 215 * dpi)
            for msg, btn in [(512, 0), (513, 1), (514, 0)]:
                win32gui.PostMessage(child, msg, btn, pos)
            time.sleep(14)
            capture(hwnd, root / 'build/models-smoke.png')

        if want_settings:
            # Close Models if open (Esc), then click avatar top-right to open Settings.
            win32gui.PostMessage(child, win32con.WM_KEYDOWN, 0x1B, 0)
            win32gui.PostMessage(child, win32con.WM_KEYUP, 0x1B, 0)
            time.sleep(0.8)
            pos = (int(42 * dpi) << 16) + int(cw - 36 * dpi)
            for msg, btn in [(512, 0), (513, 1), (514, 0)]:
                win32gui.PostMessage(child, msg, btn, pos)
            time.sleep(1.2)
            capture(hwnd, root / 'build/settings-smoke.png')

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
            win32gui.PostMessage(hwnd, win32con.WM_CLOSE, 0, 0)
            try:
                proc.wait(timeout=10)
            except subprocess.TimeoutExpired:
                proc.terminate()
                proc.wait(timeout=5)
        print('Exit code:', proc.returncode)
