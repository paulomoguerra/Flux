#!/usr/bin/env python3
"""Watches the practice window and checks what Flux says and does when it stops. Only that window is touched and no AI is used."""
import os
from pathlib import Path
import signal
import subprocess
import tempfile
import time

root = Path(__file__).resolve().parents[3]
gym = root / "DerivedData/FluxGym.app"
flux = root / "DerivedData/Build/Products/Debug/Flux.app/Contents/MacOS/Flux"
tmp = Path(tempfile.mkdtemp(prefix="flux-watch-"))


def check(mode, command, expected, pressed):
    events = tmp / f"{mode}-{abs(hash(command))}.events"
    subprocess.run(["open", "-g", "-n", "--env", f"GYM={mode}", "--env", f"GYM_LOG={events}", gym], check=True)
    while not (events.exists() and " ready" in events.read_text()):
        time.sleep(0.1)
    pid = next(line.split()[2] for line in events.read_text().splitlines() if " pid " in line)
    env = dict(os.environ, FLUX_ONLY_APP="io.github.paulomoguerra.fluxgym", FLUX_ONLY_PID=pid, FLUX_QUIET="1")
    try:
        result = subprocess.run([flux, "--headless", "--profile", "WatchCheck", "--watch", "--text", command],
                                env=env, capture_output=True, text=True, timeout=70, check=True)
        log = events.read_text()
        told = [line for line in result.stdout.splitlines() if line.startswith("TOLD")]
        assert any(expected in line for line in told), result.stdout
        assert (" press Publicar" in log) == pressed, log
        done = next(float(line.split()[0]) for line in log.splitlines() if line.endswith("finished"))
        seen = next(float(line.split()[1]) for line in told if expected in line)
        # The order that follows must not push the notice away: both are in the same reply.
        assert not pressed or any(line.startswith("[flux]") and expected in line and "Publicar" in line for line in result.stdout.splitlines()), result.stdout
        print(f"PASS {mode}: {command!r}, told {seen - done:.1f} s after it ended", flush=True)
    finally:
        os.kill(int(pid), signal.SIGTERM)


check("watch", "me avisa quando terminar", "parou de mudar", False)
check("watch-busy", "me avisa quando terminar", "não há mais nada em andamento", False)
check("watch", "quando aparecer Versão aprovada, clica em Publicar", "Apareceu “Versão aprovada”", True)
