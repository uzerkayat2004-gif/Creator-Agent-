"""Local regression check with a test tone. No network, provider or account."""
from pathlib import Path
import subprocess
import tempfile
import sys

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "openclaw-plugin"))
import creator_toolkit as kit

with tempfile.TemporaryDirectory() as folder:
    root = Path(folder)
    audio = root / "tone.wav"
    data = dict(title="Short timing", fps=8, scale=0.5, shots=[dict(durationSec=2, caption="A test")], audioPath=str(audio))
    assert not kit.render_hyperframes(data, root)["ok"]
    assert not kit.render_hyperframes(dict(data, shots=data["shots"]*13, audioPath=""), root)["ok"]
    for length in [1, 3]:
        subprocess.run([kit.find_bin("ffmpeg"), "-loglevel", "error", "-y", "-f", "lavfi", "-i", f"sine=frequency=430:duration={length}", str(audio)], check=True)
        result = kit.render_hyperframes(data, root)
        assert result["ok"], result
        probe = kit._ffmpeg_probe(Path(result["path"]))
        tracks = probe["streams"]
        assert {"audio", "video"} <= {s["codec_type"] for s in tracks}
        assert any(s.get("width")==1080 and s.get("height")==1920 for s in tracks)
        assert abs(float(probe["format"]["duration"]) - max(length, 2)) < .15, probe
        print("Verified 1080x1920 video and audio", length, result["durationSec"])

