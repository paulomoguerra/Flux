#!/usr/bin/env python3
"""Run after gym/build.sh and a Debug build. Only the private practice window receives actions."""
from pathlib import Path
import os
import signal
import subprocess
import sys
import tempfile
import time

root = Path(__file__).resolve().parents[3]
gym = root / "DerivedData/FluxGym.app"
flux = root / "DerivedData/Build/Products/Debug/Flux.app/Contents/MacOS/Flux"
tmp = Path(tempfile.mkdtemp(prefix="flux-chat-"))
print("Practice logs", tmp, flush=True)


def check(mode, provider=None):
    run = mode if provider is None else f"{mode}-{provider}"
    events = tmp / f"{run}.events"
    subprocess.run(["open", "-g", "-n", "--env", f"GYM={mode}", "--env", f"GYM_LOG={events}", gym], check=True)
    for _ in range(60):
        if events.exists() and " ready" in events.read_text():
            break
        time.sleep(0.1)
    pid = next(line.split()[2] for line in events.read_text().splitlines() if " pid " in line)
    assert pid.isdigit() and int(pid) > 1
    env = dict(os.environ, FLUX_ONLY_APP="io.github.paulomoguerra.fluxgym", FLUX_ONLY_PID=pid, FLUX_QUIET="1")
    try:
        assert " ready" in events.read_text()
        commands = ["abre a conversa com o Murilo", "escreve pra ele que já saí", "clica em enviar"]
        normal = mode in ("chat", "deaf")
        if normal:
            commands += ["manda pra Ana que amanhã sim", "abre a conversa com a Tia Celina", "abre a conversa com o Roberto"]
        if mode == "chat-scroll":
            env["FLUX_GYM_CHAT_SCROLL"] = "1"
            commands = ["Rola pra baixo.", "Rola pra cima.", "Desce tudo.", "Rola pra baixo."]
        args = [flux, "--headless", "--profile", "SpeedChat"]
        if mode == "group":
            env["FLUX_TEST_WORKSPACE"] = str(tmp)
            args = [flux, "--headless", "--profile", f"ReplyCheck{provider}", "--brain", provider, "--first"]
            commands = [
                "Escreve uma mensagem de resposta pro Murilo Campos dizendo que vou chegar mais tarde.",
                "Por que você não o conseguiu escrever?",
                "Nesse grupo.",
                "Envia.",
                "O que eu te pedi?",
            ]
        for command in commands:
            args.extend(["--text", command])
        result = subprocess.run(args, env=env, capture_output=True, text=True, timeout=45, check=True)
        (tmp / f"{run}.log").write_text(result.stdout)
        log = events.read_text()
        if mode == "group":
            assert " chat " not in log and " search " not in log and " called " not in log, log
            assert log.count(" sent ") == 1 and " sent Clube do Livro: Vou chegar mais tarde." in log, log
            assert "Você pediu" in result.stdout and "Enviei para Clube do Livro" in result.stdout, result.stdout
            assert "→ no" not in result.stdout and "→ yes" not in result.stdout, result.stdout
            print(f"PASS {mode} {provider}", flush=True)
            return
        if mode == "chat-scroll":
            positions = [int(line.split()[2]) for line in log.splitlines() if " messages " in line]
            assert " wrong " not in log and " key " not in log, log
            assert all(line.endswith(" 0") for line in log.splitlines() if " sidebar " in line), log
            assert max(positions[:-1]) > 0 and positions[-2] == 0 and positions[-1] > 2000, log
            assert log.count(" jump") == 1 and "A conversa não se moveu" in result.stdout
            assert "Rolei a conversa para baixo." in result.stdout and "Rolei a conversa para cima." in result.stdout
            assert "Cheguei à mensagem mais recente." in result.stdout
            print(f"PASS {mode}", flush=True)
            return
        assert " called " not in log and " chat Murilo Campos" in log, log
        sent = [line.split(" sent ")[1] for line in log.splitlines() if " sent " in line]
        if normal:
            assert sent == ["Murilo Campos: Já saí"], log
            assert "Enviei para Murilo Campos" in result.stdout and "mais de uma conversa" in result.stdout
            assert " chat Tia Celina" in log and " chat Roberto Lima" in log, log
        else:
            assert f" {mode}" in log and not sent and "Enviei" not in result.stdout, log
            assert "Não consegui confirmar" in result.stdout, result.stdout
        print(f"PASS {mode}", flush=True)
    finally:
        os.kill(int(pid), signal.SIGTERM)


for scenario in ("chat", "deaf", "switched", "changed", "chat-scroll"):
    check(scenario)

# Explicit opt-in only. Uses synthetic text with the signed-in subscription.
for provider in sys.argv[1:]:
    if provider in ("codex", "claude"):
        check("group", provider)
