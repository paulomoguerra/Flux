#!/usr/bin/env python3
"""Adds something to a job while a brain works on the practice window. Uses the signed-in subscriptions: pass codex and/or claude."""
import os
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import time

root = Path(__file__).resolve().parents[3]
gym = root / "DerivedData/FluxGym.app"
flux = root / "DerivedData/Build/Products/Debug/Flux.app/Contents/MacOS/Flux"
tmp = Path(tempfile.mkdtemp(prefix="flux-addition-"))


def check(provider, name, mode, command, meanwhile, holds, shows=None):
    events = tmp / f"{provider}-{name}.events"
    subprocess.run(["open", "-g", "-n", "--env", f"GYM={mode}", "--env", f"GYM_LOG={events}", gym], check=True)
    while not (events.exists() and " ready" in events.read_text()):
        time.sleep(0.1)
    pid = next(line.split()[2] for line in events.read_text().splitlines() if " pid " in line)
    env = dict(os.environ, FLUX_ONLY_APP="io.github.paulomoguerra.fluxgym", FLUX_ONLY_PID=pid, FLUX_QUIET="1", FLUX_TEST_WORKSPACE=str(tmp))
    try:
        started = time.time()
        result = subprocess.run([flux, "--headless", "--profile", f"Addition{provider}", "--brain", provider, "--first", "--text", command, "--meanwhile", meanwhile],
                                env=env, capture_output=True, text=True, timeout=200, check=True)
        log = [line.split(" ", 1)[1] for line in events.read_text().splitlines() if " " in line]
        last = {field: next((line[len(field) + 1:] for line in reversed(log) if line.startswith(field + " ")), "") for field in ("title", "message")}
        ok = holds(last, log) and (shows is None or shows(result.stdout))
        print(f"{'PASS' if ok else 'FAIL'} {provider} {name}, {time.time() - started:.0f} s", flush=True)
        if not ok:
            print(result.stdout, log)
    finally:
        os.kill(int(pid), signal.SIGTERM)


for provider in sys.argv[1:]:
    check(provider, "changes the job", "", "Escreve Lista no campo Título e depois escreve Oi no campo Mensagem.", "e em vez de Oi escreve Fim no campo Mensagem",
          lambda last, log: last == {"title": "Lista", "message": "Fim"})
    check(provider, "holds the send", "group", "Manda uma mensagem nesse grupo dizendo que vou chegar mais tarde.", "mas não envia ainda",
          lambda last, log: not any(line.startswith("sent ") for line in log) and any(line.startswith("draft ") and len(line) > 30 for line in log))
    check(provider, "keeps the added words", "group", "Manda nesse grupo: chego às 10.", "e inclui que levo o bolo",
          lambda last, log: not any(line.startswith("sent ") for line in log) and any(line.startswith("draft ") and "bolo" in line for line in log))
    # A question on the side is answered on the side, before the end, and the job still gets done.
    check(provider, "answers meanwhile", "", "Escreve Lista no campo Título, depois escreve Oi no campo Mensagem e depois clica em Salvar.", "qual é a capital da Austrália?",
          lambda last, log: last == {"title": "Lista", "message": "Oi"} and "press Salvar" in log,
          lambda told: "Camberra" in told or "Canberra" in told)
