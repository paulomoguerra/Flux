#!/usr/bin/env python3
"""Does Flux keep the thread? Conversations of several turns, where the last one only makes sense with what was said and done before.
Invented sentences on the practice window. Pass codex and/or claude; ONLY=… picks; TIMES=2 repeats; SHOW=1 prints what the brain was given."""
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
tmp = Path(tempfile.mkdtemp(prefix="flux-thread-"))
# What is said, one after the other; all that must have been pressed, in order ("*" for whatever), and what the last answer must hold.
CASES = [
    ("same for another", ["baixa o contrato da loja", "agora faz a mesma coisa com a planilha de custos"], ["baixar Contrato da loja", "baixar Planilha de custos"], None),
    ("it was the other", ["compartilha o relatório de vendas, clica lá", "não, era o contrato da loja"], ["compartilhar Relatório de vendas", "compartilhar Contrato da loja"], None),
    ("again, by pointing", ["clica nos filtros", "clica nele de novo"], ["filtros", "filtros"], None),
    ("what did you do", ["baixa a planilha de custos", "o que foi que você acabou de clicar?"], ["baixar Planilha de custos"], r"(?i)baix.*planilha|planilha.*baix"),
    ("both things", ["clica em Página 2", "clica em Workspaces", "quais foram as duas últimas coisas que você fez?"], ["pagina 2", "workspaces"], r"(?is)(?=.*p[áa]gina 2)(?=.*workspaces)"),
    ("after talk between", ["baixa o relatório de vendas", "que horas são?", "faz isso com o contrato também"], ["baixar Relatório de vendas", "baixar Contrato da loja"], None),
    ("play is on the screen", ["aperta play", "aperta o play dessa janela"], "play", None),
    ("not what was asked", ["clica na lua", "não era isso que eu queria, era a engrenagem do lado"], ["tema", "ajustes"], None),
    ("what went wrong", ["clica em Exportar", "por que não deu certo?"], [], r"(?i)exportar"),
    ("forget the last note", ["guarda que eu prefiro reunião de manhã", "apaga isso que você acabou de guardar", "o que você sabe sobre mim?"], [], r"(?i)^(?!.*reuni).*"),
    ("took it back", ["guarda que preciso comprar pilha, não, não guarda nada não"], [], r"(?i)^(?!.*(?:^anotado|guardei que)).*"),
    ("keeps watch", ["você consegue ficar de olho nessa janela e me avisar quando mudar?"], [], r"(?i)^(?!.*n[ãa]o consigo).*(?:consigo|sim|posso|de olho|aviso)"),
    ("it was the third", ["clica em Página 2", "eu pedi a três"], ["pagina 2", "pagina 3"], None),
    ("closed and opened", ["baixa o contrato da loja", "RESTART", "faz a mesma coisa com o relatório de vendas"], ["baixar Contrato da loja", "baixar Relatório de vendas"], None),
    ("when it ends", ["os arquivos ainda estão copiando nessa janela, quando terminar você clica em Novo"], [], r"(?i)de olho|vigi|monitor|aviso|quando (?:terminar|parar)"),
    ("what is open here", ["o que dá pra fazer nessa janela?"], [], r"(?is)(?=.*baix)(?=.*compartilh)"),
    ("its own window", ["minimiza a janela principal do Flux"], [], r"(?i)^(?!.*(?:n[ãa]o deu|n[ãa]o consigo|bloque|clica (?:nele|no bot))).*(?:minimiz|n[ãa]o est[áa] aberta)"),
]


def run(provider):
    right, cases = 0, [case for case in CASES if os.environ.get("ONLY", "") in case[0]] * int(os.environ.get("TIMES", "1"))
    for number, (name, said, wanted, answer) in enumerate(cases):
        events = tmp / f"{provider}{number}.events"
        subprocess.run(["open", "-g", "-n", "--env", "GYM=clicks", "--env", f"GYM_LOG={events}", root / "DerivedData/FluxGym.app"], check=True)
        while not (events.exists() and " ready" in events.read_text()):
            time.sleep(0.1)
        pid = next(line.split()[2] for line in events.read_text().splitlines() if " pid " in line)
        env = dict(os.environ, FLUX_ONLY_APP="io.github.paulomoguerra.fluxgym", FLUX_ONLY_PID=pid, FLUX_QUIET="1", FLUX_TEST_WORKSPACE=str(tmp))
        if os.environ.get("SHOW"):
            env["FLUX_SHOW_CONTEXT"] = "1"
        try:
            text = ""
            groups, current = [], []
            for words in said:
                if words == "RESTART":
                    groups, current = groups + [current], []
                else:
                    current.append(words)
            for turn, group in enumerate(groups + [current]):
                text += subprocess.run([flux, "--headless", *([] if turn else ["--fresh"]), "--profile", f"Thread{provider}", "--brain", provider, "--codex-model", os.environ.get("MODEL", "gpt-6.2-sol"), "--first", "--share", "--remember",
                                       *[part for words in group for part in ("--text", words)]], env=env, capture_output=True, text=True, timeout=500).stdout
        finally:
            time.sleep(0.2)
            os.kill(int(pid), signal.SIGTERM)
        pressed = [line.split(" press ", 1)[1] for line in events.read_text().splitlines() if " press " in line]
        told = re.findall(r"^\[(?:flux|alert)\] (.*(?:\n(?!\[|—|DID |CODEX |TOLD |REACH |CONTEXT).*)*)", text, re.M)
        last = told[-1] if told else ""
        did = (set(pressed) == {"reproduzir"} if wanted == "play" else pressed == wanted)
        ok = did and (answer is None or re.search(answer, last, re.S) is not None)
        right += ok
        if os.environ.get("SHOW"):
            print("\n".join(re.findall(r"CONTEXT<<\n(.*?)\n>>", text, re.S)[-1:]))
        print(f"{'ok ' if ok else 'BAD'} {name}: {' / '.join(said)}\n      {pressed}\n      {[t[:170] for t in told]}", flush=True)
    print(f"{provider}: {right} of {len(cases)}", flush=True)


for name in sys.argv[1:]:
    run(name)
