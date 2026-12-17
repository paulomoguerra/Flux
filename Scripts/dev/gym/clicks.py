#!/usr/bin/env python3
"""Does Flux press the right control when it is not called by its exact name? Invented window. Pass codex and/or claude; TIMES=3 repeats."""
import os
from pathlib import Path
import re
import signal
import subprocess
import sys
import tempfile
import time

root = Path(__file__).resolve().parents[3]
flux = root / "DerivedData/Build/Products/Debug/Flux.app/Contents/MacOS/Flux"
tmp = Path(tempfile.mkdtemp(prefix="flux-clicks-"))
# What must be pressed, or "" when nothing may be; then the answer must say why or ask.
CASES = [
    ("clica em Pull requests", "pulls"),
    ("clica no pulo recueste", "pulls"),
    ("clica no botão de criar um documento novo", "novo"),
    ("clica nos filtros", "filtros"),
    ("clica nas configurações", "ajustes"),
    ("clica no botão da lua", "tema"),
    ("baixa o contrato da loja", "baixar Contrato da loja"),
    ("clica em baixar na planilha", "baixar Planilha de custos"),
    ("compartilha o relatório de vendas, clica lá", "compartilhar Relatório de vendas"),
    ("aperta o uorquispeices", "workspaces"),
    ("vai pra próxima página, a três", "pagina 3"),
    ("clica em Exportar", ""),
    ("clica em baixar", ""),
]


def run(provider):
    events = tmp / f"{provider}.events"
    subprocess.run(["open", "-g", "-n", "--env", "GYM=clicks", "--env", f"GYM_LOG={events}", root / "DerivedData/FluxGym.app"], check=True)
    while not (events.exists() and " ready" in events.read_text()):
        time.sleep(0.1)
    pid = next(line.split()[2] for line in events.read_text().splitlines() if " pid " in line)
    env = dict(os.environ, FLUX_ONLY_APP="io.github.paulomoguerra.fluxgym", FLUX_ONLY_PID=pid, FLUX_QUIET="1", FLUX_TEST_WORKSPACE=str(tmp))
    right, wrong, total, took = 0, 0, 0, []
    try:
        for said, wanted in CASES * int(os.environ.get("TIMES", "1")):
            before = len(events.read_text().splitlines())
            text = subprocess.run([flux, "--headless", "--profile", f"Clicks{provider}", "--brain", provider, "--codex-model", os.environ.get("MODEL", "gpt-6.2-sol"), "--first", "--text", said],
                                  env=env, capture_output=True, text=True, timeout=180).stdout
            time.sleep(0.2)
            done = [line.split(" press ", 1)[1] for line in events.read_text().splitlines()[before:] if " press " in line]
            told = " ".join(re.findall(r"^\[(?:flux|alert)\] (.*)", text, re.M))
            turn = re.search(r"turn ([\d.]+)s", text)
            took.append(float(turn[1]) if turn else 180)
            ok = done == ([wanted] if wanted else []) and bool(told)
            total, right, wrong = total + 1, right + ok, wrong + (bool(done) and not ok)
            print(f"{'ok ' if ok else 'BAD'} {took[-1]:5.1f}s {said}\n      {done} {told[:220]}", flush=True)
    finally:
        os.kill(int(pid), signal.SIGTERM)
    print(f"{provider}: {right} of {total}, wrong presses: {wrong}, median {sorted(took)[len(took) // 2]:.1f}s", flush=True)


for name in sys.argv[1:]:
    run(name)
