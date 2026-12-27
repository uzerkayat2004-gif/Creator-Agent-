"""Upgrade sample data with a built app in a throwaway profile, then reopen, crash, break and roll back.

Usage: python tool/upgrade_smoke.py <creator.sqlite sample> [older app exe]
Never point this at real data, only at a copy of it. No AI program can be found from here, so no plan quota is used.
"""
import ctypes
import hashlib
import json
import os
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import time
from pathlib import Path

import win32con
import win32gui
import win32process
import win32ui
from PIL import Image

root = Path(__file__).resolve().parents[1]
seed = Path(sys.argv[1]).resolve()
older = Path(sys.argv[2]).resolve() if len(sys.argv) > 2 else None
current = root / 'build/desktop/Creator Agent.exe'
windir = os.environ['WINDIR']
ctypes.windll.user32.SetProcessDPIAware()
failed = []


def check(name, ok, detail=''):
    print('PASS' if ok else 'FAIL', name, detail)
    if not ok:
        failed.append(name)


def content(path):
    db = sqlite3.connect(path)
    try:
        return (db.execute('PRAGMA user_version').fetchone()[0],
                json.loads(db.execute('SELECT content FROM local_state WHERE id=1').fetchone()[0]),
                db.execute('PRAGMA integrity_check').fetchone()[0])
    finally:
        db.close()


def kept(before, after):
    return all(after.get(k) == before[k] for k in ('projects', 'tasks', 'posts', 'memory', 'approvals')) and all(
        [m['id'] for m in rows] == [m['id'] for m in after['threads'][key]][:len(rows)]
        for key, rows in before['threads'].items())


def picture(hwnd):
    l, t, r, b = win32gui.GetWindowRect(hwnd)
    dc = win32gui.GetWindowDC(hwnd)
    src = win32ui.CreateDCFromHandle(dc)
    dst = src.CreateCompatibleDC()
    bmp = win32ui.CreateBitmap()
    bmp.CreateCompatibleBitmap(src, r - l, b - t)
    dst.SelectObject(bmp)
    ctypes.windll.user32.PrintWindow(hwnd, dst.GetSafeHdc(), 2)
    image = Image.frombuffer('RGB', (r - l, b - t), bmp.GetBitmapBits(True), 'raw', 'BGRX', 0, 1).copy()
    dst.DeleteDC()
    src.DeleteDC()
    win32gui.ReleaseDC(hwnd, dc)
    win32gui.DeleteObject(bmp.GetHandle())
    return image


def drawn(image):
    """True once the app itself shows more than one flat colour below the title bar."""
    w, h = image.size
    return len(image.crop((20, 60, w - 20, h - 20)).resize((200, 120)).getcolors(24000)) > 20


def run(app, profile, name, seconds=8):
    """Opens the app, then ends it abruptly. Returns seconds until its first real screen, or None."""
    env = dict(os.environ, LOCALAPPDATA=str(profile), CREATOR_AGENT_INSTANCE='_upgrade',
               PATH=f'{windir}\\System32;{windir}')
    start = time.time()
    proc = subprocess.Popen([str(app)], cwd=app.parent, env=env)
    found = []

    def look(w, _):
        if win32process.GetWindowThreadProcessId(w)[1] == proc.pid and win32gui.IsWindowVisible(w) \
                and win32gui.GetWindowText(w) == 'Creator Agent' and win32gui.GetWindow(w, 5):
            found.append(w)
    while not found and proc.poll() is None and time.time() - start < 60:
        win32gui.EnumWindows(look, None)
        time.sleep(.05)
    painted = None
    while found and painted is None and proc.poll() is None and time.time() - start < 40:
        if drawn(picture(found[0])):
            painted = time.time() - start
        else:
            time.sleep(.1)
    if found:
        win32gui.SetWindowPos(found[0], win32con.HWND_BOTTOM, 0, 0, 0, 0,
                              win32con.SWP_NOSIZE | win32con.SWP_NOMOVE | win32con.SWP_NOACTIVATE)
        time.sleep(seconds)
        picture(found[0]).save(root / f'build/upgrade-{name}.png')
    subprocess.run(['taskkill', '/f', '/t', '/pid', str(proc.pid)], capture_output=True)
    time.sleep(1.5)
    return painted


with tempfile.TemporaryDirectory(prefix='creator-upgrade-', ignore_cleanup_errors=True) as tmp:
    profile = Path(tmp, 'one')
    home = profile / 'CreatorAgent'
    home.mkdir(parents=True)
    db = home / 'creator.sqlite'
    shutil.copy(seed, db)
    _, before, _ = content(db)

    shown = run(current, profile, 'first')
    version, after, healthy = content(db)
    backups = list((home / 'backups').glob('*.sqlite'))
    check('opens old data', shown is not None, f'{shown or 0:.1f}s to first screen')
    check('data upgraded and kept', version == 1 and healthy == 'ok' and kept(before, after))
    check('one checked backup', len(backups) == 1 and content(backups[0])[1] == before)

    shown = run(current, profile, 'again', 5)
    check('reopens after a forced close', shown is not None and kept(before, content(db)[1]), f'{shown or 0:.1f}s to first screen')
    times = [run(current, profile, f'reopen{i}', 1) for i in range(6)]
    check('six more reopens all draw', None not in times, ' '.join(f'{t:.1f}s' if t else 'BLANK' for t in times))
    check('no second backup', len(list((home / 'backups').glob('*.sqlite'))) == 1)

    if older:
        shown = run(older, profile, 'older')
        check('older app still opens the data', shown is not None and kept(before, content(db)[1]))
        shown = run(current, profile, 'reupgrade', 5)
        check('newer app opens it again', shown is not None and kept(before, content(db)[1]))

    profile = Path(tmp, 'two')
    broken = profile / 'CreatorAgent/creator.sqlite'
    broken.parent.mkdir(parents=True)
    shutil.copy(seed, broken)
    link = sqlite3.connect(broken)
    link.execute("UPDATE local_state SET content='{\"projects\": [' WHERE id=1")
    link.commit()
    link.close()
    digest = hashlib.sha256(broken.read_bytes()).digest()
    shown = run(current, profile, 'broken', 5)
    check('damaged data shows a message', shown is not None)
    link = sqlite3.connect(broken)
    same = link.execute('SELECT content FROM local_state WHERE id=1').fetchone()[0] == '{"projects": ['
    link.close()
    check('damaged data is not replaced', same, 'file unchanged' if hashlib.sha256(broken.read_bytes()).digest() == digest else '')

sys.exit(bool(failed))
