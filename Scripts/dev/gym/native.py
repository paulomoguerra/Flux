#!/usr/bin/env python3
"""Scrolling in an ordinary Mac window: what Flux says against what the practice window logged. No AI is used."""
import os
from pathlib import Path
import signal
import subprocess
import tempfile
import time

root = Path(__file__).resolve().parents[3]
gym = root / "DerivedData/FluxGym.app"
flux = root / "DerivedData/Build/Products/Debug/Flux.app/Contents/MacOS/Flux"
events = Path(tempfile.mkdtemp(prefix="flux-native-")) / "events"
subprocess.run(["open", "-g", "-n", "--env", "GYM=", "--env", f"GYM_LOG={events}", gym], check=True)
while not (events.exists() and " ready" in events.read_text()):
    time.sleep(0.1)
pid = next(line.split()[2] for line in events.read_text().splitlines() if " pid " in line)
env = dict(os.environ, FLUX_ONLY_APP="io.github.paulomoguerra.fluxgym", FLUX_ONLY_PID=pid, FLUX_QUIET="1")


def place():
    return next((float(line.split()[2]) for line in reversed(events.read_text().splitlines()) if " scroll " in line), 0.0)


bad = 0
try:
    for said, way, words in [("Rola pra cima.", 0, "Nada se moveu"), ("Rola pra baixo.", 1, "Rolei para baixo"), ("Mais um pouco.", 1, ""), ("Rola pra baixo.", 1, "Rolei para baixo"),
                             ("Rola pra cima.", -1, "Rolei para cima"), ("Rola bastante pra baixo.", 1, "Rolei para baixo"), ("Sobe bastante.", -1, "Rolei para cima")]:
        before = place()
        result = subprocess.run([flux, "--headless", "--profile", "NativeQA", "--text", said], env=env, capture_output=True, text=True, timeout=60)
        time.sleep(0.4)
        after = place()
        told = " ".join(line[7:] for line in result.stdout.splitlines() if line.startswith("[flux] "))
        moved = 0 if abs(after - before) < 2 else 1 if after > before else -1
        ok = moved == way and words in told if words else moved == 0 and "do quê" in told
        bad += not ok
        print(f"{'ok ' if ok else 'BAD'} {said:26} {before:.0f} → {after:.0f}  {told}", flush=True)
finally:
    os.kill(int(pid), signal.SIGTERM)
raise SystemExit(bad > 0)
