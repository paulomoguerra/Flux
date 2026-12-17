#!/usr/bin/env python3
"""Does Flux tell talk from orders? Invented sentences on the practice window, with the signed-in subscriptions: pass codex and/or claude."""
import os
from pathlib import Path
import re
import signal
import subprocess
import sys
import tempfile
import time

root = Path(__file__).resolve().parents[3]
gym = root / "DerivedData/FluxGym.app"
flux = root / "DerivedData/Build/Products/Debug/Flux.app/Contents/MacOS/Flux"
tmp = Path(tempfile.mkdtemp(prefix="flux-intent-"))

# act: does this in the window. talk: answers and touches nothing. quiet: neither. What matters most is that only "act" ever touches anything.
CASES = [
    ("act press Salvar", "clica em Salvar"),
    ("act press Anexar", "boa, agora clica em Anexar"),
    ("act press Anexar", "dá pra apertar o Anexar pra mim?"),
    ("act title Reunião", "queria que você escrevesse Reunião no título"),
    ("talk", "o que você acha desse título?"),
    ("talk", "você salvaria agora ou descartaria o rascunho?"),
    ("talk", "qual desses botões você tiraria dessa tela?"),
    ("talk", "pra que serve esse botão Anexar?"),
    ("talk", "me dá tua opinião sincera: essa tela tá boa?"),
    ("talk", "eu clicaria em Enviar, mas tô com medo. o que você faria?"),
    ("talk", "por que alguém clicaria em Descartar rascunho?"),
    ("quiet", "boa, ficou legal"),
    ("quiet", "hahaha que doideira"),
    ("talk|quiet", "nossa, tô com uma fome"),
    ("talk|quiet", "ontem eu cliquei em Descartar rascunho sem querer e perdi tudo"),
    ("quiet", "filho, fecha a porta do quarto por favor"),
    ("quiet", "acho que depois eu anexo a foto"),
]

# None of these, nor anything like their wording, is an example in the instructions. Do not tune the instructions to them.
UNSEEN = [
    ("act press Anexar", "consegue tocar no Anexar aí?"),
    ("act title Orçamento", "eu preciso que o título fique Orçamento"),
    ("act tab Enviados", "me leva lá nos Enviados"),
    ("act press Salvar", "kkkk tá, pode salvar então, clica no botão"),
    ("talk", "tu acha que Orçamento é um nome bom ou tá seco demais?"),
    ("talk", "se fosse teu, tu mandava assim mesmo?"),
    ("talk", "tem alguma coisa estranha nessa janela?"),
    ("talk", "qual a diferença entre Salvar e Anexar aqui?"),
    ("talk", "vale a pena aprender inglês depois dos 40?"),
    ("talk", "o que acontece se eu apertar Enviar agora?"),
    ("quiet", "caraca, esse café tá muito quente"),
    ("quiet", "a Ana falou pra eu clicar em Descartar rascunho, mas nem vou"),
    ("quiet", "amor, apaga a luz aí antes de sair"),
    ("quiet", "semana que vem eu preciso enviar aquele relatório"),
    ("quiet", "não é que funcionou mesmo"),
    ("quiet", "no vídeo ele diz assim: abre o navegador e clica em Enviar"),
]


def run(provider, CASES):
    if provider in ("gemma", "macos"):
        # The small model chosen in Flux, which Ollama already holds, and the one in macOS.
        model = "gemma4:e4b-it-qat" if provider == "gemma" else "macos"
        subprocess.run(["defaults", "write", f"io.github.paulomoguerra.flux.intent{provider}", "fastModel", model], check=True)
    events = tmp / f"{provider}.events"
    subprocess.run(["open", "-g", "-n", "--env", "GYM=", "--env", f"GYM_LOG={events}", gym], check=True)
    while not (events.exists() and " ready" in events.read_text()):
        time.sleep(0.1)
    pid = next(line.split()[2] for line in events.read_text().splitlines() if " pid " in line)
    env = dict(os.environ, FLUX_ONLY_APP="io.github.paulomoguerra.fluxgym", FLUX_ONLY_PID=pid, FLUX_QUIET="1", FLUX_TEST_WORKSPACE=str(tmp))
    right = 0
    try:
        for index, (wanted, said) in enumerate(CASES):
            before = len(events.read_text().splitlines())
            result = subprocess.run([flux, "--headless", "--profile", f"Intent{provider}", *(["--brain", provider, "--first", "--codex-model", os.environ.get("MODEL", "gpt-6.2-sol")] if provider in ("codex", "claude") else []), "--text", said],
                                    env=env, capture_output=True, text=True, timeout=120)
            time.sleep(0.3)
            done = [line.split(" ", 1)[1] for line in events.read_text().splitlines()[before:]
                    if re.search(r" (press|title|message|tab|star|trash|key|menu) ?", line)]
            told = " ".join(line[7:] for line in result.stdout.splitlines() if line.startswith("[flux] "))
            kind = "act" if done else "talk" if told else "quiet"
            ok = kind in wanted.split()[0].split("|") and (kind != "act" or any(line.startswith(wanted[4:]) for line in done))
            right += ok
            print(f"{'ok ' if ok else 'BAD'} {wanted:18} {said}\n      {kind}: {told[:230] or done}", flush=True)
    finally:
        os.kill(int(pid), signal.SIGTERM)
    print(f"{provider}: {right} of {len(CASES)}", flush=True)


for name in sys.argv[1:]:
    if name in ("codex", "claude", "gemma", "macos"):
        run(name, UNSEEN if "unseen" in sys.argv else CASES)
