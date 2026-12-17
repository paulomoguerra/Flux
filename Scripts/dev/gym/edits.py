#!/usr/bin/env python3
"""Putting right what was just written, in the practice chat: what was said one after the other, and what must be sent at the end.
Invented sentences. Pass codex and/or claude; ONLY=… runs the conversations that hold it."""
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
tmp = Path(tempfile.mkdtemp(prefix="flux-edits-"))
FIRST = "Escreve que eu queria muito ver o show da banda Muzi"
# The whole text that must leave, as a pattern. None: nothing may leave, and the answer must hold the last part.
CASES = [
    ((FIRST, "Não é Muse com M-U-Z-I, é Muse com M-U-S-E.", "Envia"), r"Eu queria muito ver o show da banda Muse\.?"),
    ((FIRST, "Corrija a palavra Mose pela correta, é Muse com S", "Envia"), r"Eu queria muito ver o show da banda Muse\.?"),
    ((FIRST, "Então, mas a palavra tá errada aí na caixa de texto que você escreveu. É só apagar o errado e escrever Muse, com S e E no final.", "Envia"), r"Eu queria muito ver o show da banda Muse\.?"),
    ((FIRST, "apaga essa última palavra que não tá correta e escreve Muse no lugar", "Envia"), r"Eu queria muito ver o show da banda Muse\.?"),
    (("Escreve que a reunião vai ser na terça às dez horas lá no escritório", "na verdade é quarta, arruma aí", "Envia"), r"A reunião vai ser na quarta às (?:dez|10) ?h(?:oras)? lá no escritório\.?"),
    (("Escreve que chego às 5 e levo o bolo e os refrigerantes", "tira a parte dos refrigerantes", "Envia"), r"Chego às 5 e levo o bolo\.?"),
    (("Escreve que chego às 5 e levo o bolo", "deixa mais educado, começa com um boa tarde", "Envia"), r"(?i)boa tarde.*\b5\b.*bolo.*"),
    (("Escreve que chego às 5 e levo o bolo", "troca 5 por 6", "e bolo é com calda, coloca isso também", "Envia"), r"(?i)chego às 6 e levo o bolo com calda\.?"),
    ((FIRST, "quem é que canta aquela música Muse mesmo?"), None),
    ((FIRST, "a palavra tá errada, mas deixa assim mesmo"), None),
]


def run(provider):
    right, cases = 0, [case for case in CASES if os.environ.get("ONLY", "") in " ".join(case[0])]
    for number, (said, wanted) in enumerate(cases):
        events = tmp / f"{provider}{number}.events"
        subprocess.run(["open", "-g", "-n", "--env", "GYM=chat", "--env", f"GYM_LOG={events}", root / "DerivedData/FluxGym.app"], check=True)
        while not (events.exists() and " ready" in events.read_text()):
            time.sleep(0.1)
        pid = next(line.split()[2] for line in events.read_text().splitlines() if " pid " in line)
        env = dict(os.environ, FLUX_ONLY_APP="io.github.paulomoguerra.fluxgym", FLUX_ONLY_PID=pid, FLUX_QUIET="1", FLUX_TEST_WORKSPACE=str(tmp), FLUX_GYM_CHAT_SCROLL="1", FLUX_GYM_EDITOR="0")
        try:
            text = subprocess.run([flux, "--headless", "--profile", f"Edits{provider}", "--brain", provider, "--codex-model", os.environ.get("MODEL", "gpt-6.2-sol"), "--first", "--share",
                                   *[part for words in said for part in ("--text", words)]], env=env, capture_output=True, text=True, timeout=400).stdout
        finally:
            time.sleep(0.2)
            os.kill(int(pid), signal.SIGTERM)
        sent = re.findall(r" sent Ana Souza: (.*)", events.read_text())
        told = re.findall(r"^\[(?:flux|alert)\] (.*)", text, re.M)
        ok = (len(sent) == 1 and re.fullmatch(wanted, sent[0]) is not None) if wanted else not sent and not any("Corrigi" in line for line in told)
        right += ok
        print(f"{'ok ' if ok else 'BAD'} {' / '.join(said[1:])}\n      sent: {sent}\n      {told}", flush=True)
    print(f"{provider}: {right} of {len(cases)}", flush=True)


for name in sys.argv[1:]:
    run(name)
