#!/usr/bin/env python3
"""Reproduce context, dictation, playback and stale-draft cases in FluxGym only."""
import json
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
out = Path(tempfile.mkdtemp(prefix="flux-context-"))
print("Practice results", out, flush=True)


# Stands in for T3 Code's own command: writes down what it was asked and answers as T3 Code does.
t3 = out / "t3"
t3.write_text("""#!/usr/bin/env python3
import json, os, sys
open(os.environ["FLUX_T3_LOG"], "a").write(json.dumps(sys.argv[1:] + [sys.stdin.read()], ensure_ascii=False) + "\\n")
if os.environ.get("FLUX_T3_FAILS"): sys.exit("Thread not found")
print(json.dumps({"threadId": sys.argv[4], "runId": "r", "delivery": "queued"}))
""")
t3.chmod(0o755)
THREAD = "cf42ecd6-98de-4c6c-af29-1f8ce0438413"


def direct(*commands, mode, fails=False):
    """What went through the command, beside what the practice window saw."""
    log = out / "t3.log"
    log.write_text("")
    os.environ.update(FLUX_T3_COMMAND=str(t3), FLUX_T3_LOG=str(log), FLUX_T3_ENVIRONMENT="here", FLUX_T3_ADDRESS=f"t3code://app/#/here/{THREAD}", FLUX_T3_FAILS="1" if fails else "")
    try:
        response, events = run(mode, *commands, label=mode + "-direct-" + str(abs(hash(commands)) % 1000))
    finally:
        for name in ("FLUX_T3_COMMAND", "FLUX_T3_ADDRESS", "FLUX_T3_ENVIRONMENT", "FLUX_T3_FAILS"):
            os.environ.pop(name, None)
    sent = [json.loads(line) for line in log.read_text().splitlines()]
    assert all(call[:5] == ["thread", "send", "--json", THREAD, "-"] for call in sent), sent
    return response, events, [call[5] for call in sent]


def run(mode, *phrases, label=None):
    name = label or mode
    log = out / f"{name}.events"
    subprocess.run(["open", "-g", "-n", "--env", f"GYM_LOG={log}", "--env", f"GYM={mode}", gym], check=True)
    for _ in range(60):
        if log.exists() and " ready" in log.read_text():
            break
        time.sleep(0.1)
    pid = int(next(line.split()[2] for line in log.read_text().splitlines() if " pid " in line))
    assert pid > 1
    try:
        assert " ready" in log.read_text()
        editor = mode == "openbot" or mode.startswith("t3")
        env = dict(os.environ, FLUX_ONLY_APP="io.github.paulomoguerra.fluxgym", FLUX_ONLY_PID=str(pid),
                   FLUX_GYM_CHAT_SCROLL="0" if editor else "1", FLUX_GYM_EDITOR="1" if editor else "0", FLUX_GYM_T3="1" if mode.startswith("t3") else "0",
                   FLUX_QUIET="1", FLUX_TEST_WORKSPACE=str(out))
        args = [flux, "--headless", "--profile", "ChatContinuity", "--brain", "codex", "--first"]
        for text in phrases:
            args.extend(["--text", text])
        result = subprocess.run(args, env=env, timeout=45, capture_output=True, text=True, check=True)
        (out / f"{name}.log").write_text(result.stdout)
        events = log.read_text()
        for trap in [" wrong ", " voice", " called ", " search ", " chat "]:
            assert trap not in events, (trap, events)
        return result.stdout, events
    finally:
        os.kill(pid, signal.SIGTERM)


for mode, followup in [("t3", "Envia."), ("t3-queue", "Clica na setinha para cima."), ("t3-steer", "Clica em enviar.")]:
    response, events = run(mode, "Escreve ativa as automações.", followup, label=mode + "-send")
    assert events.count(" submitted ") == 1 and " submitted Ativa as automações." in events, (response, events)
    assert "T3 Code" in response, response
    print("PASS", mode, "submit", flush=True)

if "t3" in sys.argv or len(sys.argv) == 1:
    # The symbol changed to one Flux does not know: the text goes by the command, once, and leaves the field.
    response, events, sent = direct("Escreve ativa as automações.", "Envia.", "Envia.", mode="t3-symbol")
    assert sent == ["Ativa as automações."] and " submitted " not in events and "fila do T3" in response and "Não há nada escrito" in response, (response, events, sent)
    print("PASS t3 unknown symbol", flush=True)
    # The button would interrupt the agent; "na fila" was asked for.
    response, events, sent = direct("Escreve ativa as automações.", "Coloca na fila.", mode="t3-steer")
    assert sent == ["Ativa as automações."] and " submitted " not in events, (response, events, sent)
    print("PASS t3 queue instead of steer", flush=True)
    # In one breath, with or without a model in between, and the field is left alone.
    for said in ("Escreve revisa os testes e coloca na fila.", "Coloca na fila: revisa os testes", "Manda ele revisar os testes quando terminar isso"):
        response, events, sent = direct(said, mode="t3-busy")
        assert len(sent) == 1 and "testes" in sent[0] and "fila" not in sent[0] and " submitted " not in events and "assistant draft" not in events, (said, response, events, sent)
        print("PASS t3 direct:", said, "->", sent[0], flush=True)
    # What the user typed there by hand.
    response, events, sent = direct("Envia.", mode="t3-typed")
    assert events.count(" submitted Confere o log do build") == 1 and not sent, (response, events, sent)
    print("PASS t3 typed by hand", flush=True)
    response, events, sent = direct("Escreve ativa as automações.", "Envia.", mode="t3-symbol", fails=True)
    assert len(sent) == 1 and "Mantive o rascunho" in response and "Enviei" not in response, (response, events, sent)
    print("PASS t3 refusal keeps the draft", flush=True)
    response, events, sent = direct("Escreve ativa as automações.", "Envia.", mode="t3-disabled")
    assert not sent and " submitted " not in events and "Mantive o rascunho" in response, (response, events, sent)
    print("PASS t3 held by T3 Code itself", flush=True)

for mode in ("t3-changed", "t3-switched", "t3-disabled", "t3-busy", "t3-deaf"):
    response, events = run(mode, "Escreve ativa as automações.", "Envia.", "Envia.")
    assert events.count(" submitted ") == int(mode == "t3-deaf"), (response, events)
    assert "Enviei" not in response and "Não " in response, response
    print("PASS", mode, flush=True)

question = "Escreve uma mensagem pra ela perguntando que horas posso chegar lá."
for mode in ("edit-changed", "edit-switched"):
    response, events = run(mode, question, "Apaga o lá.", "Envia.")
    assert " sent " not in events and "Corrigi" not in response, (mode, events, response)
    assert " mudou" in response, response
    print("PASS", mode, flush=True)
    # The same, when only a brain can tell what the correction means.
    response, events = run(mode, question, "a última palavra tá errada, arruma aí", "Envia.", label=mode + "-brain")
    assert " sent " not in events and "Corrigi" not in response and " mudou" in response, (mode, events, response)
    print("PASS", mode, "by a brain", flush=True)

response, events = run("context", question, "Apaga o lá.", "Troca chegar por voltar.", "Envia.")
assert " sent Ana Souza: Que horas posso voltar?" in events and events.count(" sent ") == 1, (events, response)
print("PASS context", flush=True)

# An edit request can contain the words "e envia". They never belong to the
# message. Only an explicit, separate send after a verified edit commits it.
draft = "Escreve pra ela beleza, levo ele às 10"
correction = "Não, troca 10 por 11 e envia."
response, events = run("context", draft, correction, label="voice-edit")
assert " draft Ana Souza: Beleza, levo ele às 11" in events and " sent " not in events, (response, events)
assert "Corrigi" in response, response
print("PASS voice-edit", flush=True)

response, events = run("context", draft, correction, "Envia.", label="voice-edit-send")
assert events.count(" sent ") == 1 and " sent Ana Souza: Beleza, levo ele às 11" in events, (response, events)
print("PASS voice-edit-send", flush=True)

response, events = run("context", draft, "Escreve pra ela que vou amanhã", label="preserve-draft")
assert "amanhã" not in events and " sent " not in events and "outro rascunho" in response, (response, events)
print("PASS preserve-draft", flush=True)

for mode in ("notes", "empty-notes"):
    response, events = run(mode, "Aperta play no áudio dele.", "Aperta play no áudio do Bruno no WhatsApp.", "Não é para gravar.")
    assert events.count(" play received") == int(mode == "notes"), (response, events)
    assert ("Iniciei o áudio de 30 segundos" in response) == (mode == "notes"), response
    assert " sent " not in events, events
    print("PASS", mode, flush=True)

for mode, commands, expected in [
        ("openbot", ["Escreve, qual o status de hoje?"], "Qual o status de hoje?"),
        ("t3", ["Nesse chat escreve assim.", "Confira os logs e prepare um resumo."], "Confira os logs e prepare um resumo.")]:
    response, events = run(mode, *commands)
    assert "assistant draft " + expected in events and "Escrevi no chat aberto." in response, (response, events)
    print("PASS", mode, flush=True)
