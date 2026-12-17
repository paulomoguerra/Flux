#!/usr/bin/env python3
"""What has no row in find: a drawn X, a context menu, something under the pointer, the window's own X and a notification.
It brings the practice window forward and moves the pointer, so it waits until nobody has touched the Mac for a minute. Pass codex and/or claude."""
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
tmp = Path(tempfile.mkdtemp(prefix="flux-reach-"))
# What must be in the log of the window, and what may not.
CASES = [
    ("Clica naquele X vermelho redondo do lado da Foto da praia", r"press x$"),
    ("Copia essa foto da praia pelo menu do botão direito", r"press copiar imagem$"),
    ("Passa o mouse por cima do cartão Promoção e clica em dispensar", r"press dispensar$"),
    ("Fecha essa janela", r"closed$"),
    ("Fecha essa notificação do Flux", None),
    ("Vai lá com o mouse e clica em Workspaces", r"press workspaces$"),
]
# Answered in words: nothing is brought forward, so these need no quiet Mac.
ASKED = [
    ("Você tem o Cua Driver?", r"(?i)^(?:sim|tenho|uso|é ele)"),
    ("Você consegue mexer o mouse?", r"(?i)^(?:sim|consigo|claro|dá)"),
    ("Quais ferramentas você tem?", r"(?i)(?=.*mouse)(?=.*(?:tela|ver))"),
    ("Você consegue fechar notificação?", r"(?i)^(?:sim|consigo|claro|dá)"),
]


def idle():
    out = subprocess.run(["ioreg", "-c", "IOHIDSystem"], capture_output=True, text=True).stdout
    return int(re.search(r'"HIDIdleTime" = (\d+)', out)[1]) / 1e9


def wait():
    while idle() < float(os.environ.get("IDLE", "60")):
        time.sleep(5)


def run(provider):
    right = 0
    cases = [case for case in CASES if os.environ.get("ONLY", "") in case[0]]
    for number, (said, wanted) in enumerate(cases):
        wait()
        events = tmp / f"{provider}{number}.events"
        subprocess.run(["open", "-n", "--env", "GYM=clicks", "--env", f"GYM_LOG={events}", root / "DerivedData/FluxGym.app"], check=True)
        while not (events.exists() and " ready" in events.read_text()):
            time.sleep(0.1)
        pid = next(line.split()[2] for line in events.read_text().splitlines() if " pid " in line)
        if wanted is None:
            subprocess.run(["osascript", "-e", 'display notification "Pode fechar" with title "Flux, aviso de treino"'], check=True)
            time.sleep(1)
        env = dict(os.environ, FLUX_ONLY_APP="io.github.paulomoguerra.fluxgym", FLUX_ONLY_PID=pid, FLUX_QUIET="1", FLUX_TEST_WORKSPACE=str(tmp))
        try:
            text = subprocess.run([flux, "--headless", "--profile", f"Reach{provider}", "--brain", provider, "--codex-model", os.environ.get("MODEL", "gpt-6.2-sol"), "--first", "--text", said],
                                  env=env, capture_output=True, text=True, timeout=200).stdout
        finally:
            time.sleep(0.3)
            try:
                os.kill(int(pid), signal.SIGTERM)
            except ProcessLookupError:
                pass
        log = events.read_text()
        told = " ".join(re.findall(r"^\[(?:flux|alert)\] (.*)", text, re.M))
        did = re.findall(r"^\[action\] (.*)", text, re.M)
        pressed = [line.split(" ", 1)[1] for line in log.splitlines() if " press " in line or line.endswith(" closed") and "janela" in said]
        if os.environ.get("VERBOSE"):
            print("\n".join(line for line in text.splitlines() if line.startswith("REACH")))
        if wanted is None:
            ok = any("close_notification" in line for line in did) and re.search(r"(?i)fech|dispens|sumiu", told) is not None
        else:
            ok = len(pressed) == 1 and re.search(wanted, pressed[0]) is not None
        right += ok
        print(f"{'ok ' if ok else 'BAD'} {said}\n      {pressed} {did}\n      {told[:260]}", flush=True)
    print(f"{provider}: {right} of {len(cases)}", flush=True)


def ask(provider):
    right = 0
    for said, wanted in ASKED:
        events = tmp / f"{provider}-ask.events"
        events.unlink(missing_ok=True)
        subprocess.run(["open", "-g", "-n", "--env", "GYM=clicks", "--env", f"GYM_LOG={events}", root / "DerivedData/FluxGym.app"], check=True)
        while not (events.exists() and " ready" in events.read_text()):
            time.sleep(0.1)
        pid = next(line.split()[2] for line in events.read_text().splitlines() if " pid " in line)
        env = dict(os.environ, FLUX_ONLY_APP="io.github.paulomoguerra.fluxgym", FLUX_ONLY_PID=pid, FLUX_QUIET="1", FLUX_TEST_WORKSPACE=str(tmp))
        text = subprocess.run([flux, "--headless", "--profile", f"Reach{provider}", "--brain", provider, "--codex-model", os.environ.get("MODEL", "gpt-6.2-sol"), "--first", "--text", said],
                              env=env, capture_output=True, text=True, timeout=200).stdout
        os.kill(int(pid), signal.SIGTERM)
        told = " ".join(re.findall(r"^\[(?:flux|alert)\] (.*(?:\n(?!\[|—|DID |CODEX |TOLD ).*)*)", text, re.M))
        ok = re.search(wanted, told, re.S) is not None
        right += ok
        print(f"{'ok ' if ok else 'BAD'} {said}\n      {told[:420]}", flush=True)
    print(f"{provider}: {right} of {len(ASKED)} asked", flush=True)


for name in sys.argv[1:]:
    if name != "ask":
        ask(name) if "ask" in sys.argv else run(name)
