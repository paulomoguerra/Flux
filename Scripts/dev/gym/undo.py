#!/usr/bin/env python3
"""Writes in the practice window and undoes it, then checks what the window really holds. No AI is used."""
import os
from pathlib import Path
import signal
import subprocess
import tempfile
import time

root = Path(__file__).resolve().parents[3]
gym = root / "DerivedData/FluxGym.app"
flux = root / "DerivedData/Build/Products/Debug/Flux.app/Contents/MacOS/Flux"
tmp = Path(tempfile.mkdtemp(prefix="flux-undo-"))


def check(name, mode, commands, expected, last):
    events = tmp / f"{name}.events"
    subprocess.run(["open", "-g", "-n", "--env", f"GYM={mode}", "--env", f"GYM_LOG={events}", gym], check=True)
    while not (events.exists() and " ready" in events.read_text()):
        time.sleep(0.1)
    pid = next(line.split()[2] for line in events.read_text().splitlines() if " pid " in line)
    env = dict(os.environ, FLUX_ONLY_APP="io.github.paulomoguerra.fluxgym", FLUX_ONLY_PID=pid, FLUX_QUIET="1")
    try:
        args = [flux, "--headless", "--profile", "UndoCheck"]
        for command in commands:
            args += ["--text", command]
        result = subprocess.run(args, env=env, capture_output=True, text=True, timeout=60, check=True)
        log = [line.split(" ", 1)[1] for line in events.read_text().splitlines() if " " in line]
        for words in expected:
            assert words in result.stdout, (words, result.stdout, log)
        field = last.split(" ")[0]
        assert [line for line in log if line.startswith(field + " ")][-1] == last, (last, log)
        print(f"PASS {name}", flush=True)
    finally:
        os.kill(int(pid), signal.SIGTERM)


check("write", "", ["escreve Comprar pão no título", "desfaz tudo"], ["tirei o texto no Flux Gym"], "title ")
check("keeps the rest", "", ["escreve Lista no título", "escreve nova no título", "desfaz tudo"], ["Desfiz"], "title Lista")
check("draft", "group", ["escreve uma mensagem dizendo que já saí", "desfaz tudo"], ["tirei o texto"], "draft Clube do Livro: ")
check("sent", "chat", ["manda pro Murilo que já saí", "desfaz tudo"], ["Isto não tem volta: “Enviar”"], "sent Murilo Campos: Já saí")
check("replaced", "", ["escreve Lista no título", "troca o título por Compras", "desfaz tudo"], ["Troquei Título por “Compras”", "Desfiz"], "title Lista")
check("cleared", "", ["escreve Lista no título", "limpa o título", "desfaz tudo"], ["Limpei Título", "Desfiz"], "title Lista")
check("two orders", "", ["troca o título por Compras e clica em Salvar"], ["Troquei Título por “Compras”"], "press Salvar")
