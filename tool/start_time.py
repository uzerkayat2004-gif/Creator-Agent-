"""Times each step of opening a packaged build on throwaway data. Windows only.

python tool/start_time.py "build/desktop/Creator Agent.exe" [seed.sqlite] [runs]
"""
import os, shutil, subprocess, sys, tempfile, time
from pathlib import Path

app = Path(sys.argv[1]).resolve()
seed = sys.argv[2] if len(sys.argv) > 2 else None
runs = int(sys.argv[3]) if len(sys.argv) > 3 else 5
quiet = subprocess.STARTUPINFO()
quiet.dwFlags = subprocess.STARTF_USESHOWWINDOW
quiet.wShowWindow = 4  # Shown without taking the keyboard.

with tempfile.TemporaryDirectory(prefix='creator-start-', ignore_cleanup_errors=True) as tmp:
    home = Path(tmp, 'CreatorAgent')
    home.mkdir()
    if seed:
        shutil.copy(seed, home / 'creator.sqlite')
    for i in range(runs):
        log = Path(tmp, f'run{i}')
        env = dict(os.environ, LOCALAPPDATA=tmp, CREATOR_AGENT_INSTANCE='_start', CREATOR_AGENT_FRAME_LOG=str(log),
                   PATH=f"{os.environ['WINDIR']}\\System32;{os.environ['WINDIR']}")
        start = time.time() * 1000
        proc = subprocess.Popen([str(app)], cwd=app.parent, env=env, startupinfo=quiet)
        marks = Path(f'{log}.start')
        while time.time() * 1000 - start < 30000:
            if marks.exists() and 'drawn' in marks.read_text():
                break
            time.sleep(.05)
        time.sleep(.5)
        subprocess.run(['taskkill', '/f', '/t', '/pid', str(proc.pid)], capture_output=True)
        lines = marks.read_text().splitlines() if marks.exists() else []
        print(f'run {i + 1}:', ' | '.join(f"{line.split(' ', 1)[1]} {int(line.split()[0]) - start:.0f}" for line in lines) or 'no marks')
        time.sleep(1)
