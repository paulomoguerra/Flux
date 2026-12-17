#!/usr/bin/env python3
"""Does Flux start coding threads on the right agent and project, and only when asked? A stand-in for T3 Code writes down what it is told:
no real thread is started or read. BRAIN=claude tries the other provider; ONLY=… runs the sentences that hold it."""
import json
import os
from pathlib import Path
import re
import signal
import sqlite3
import subprocess
import sys
import tempfile
import time

root = Path(__file__).resolve().parents[3]
flux = root / "DerivedData/Build/Products/Debug/Flux.app/Contents/MacOS/Flux"
tmp = Path(tempfile.mkdtemp(prefix="flux-threads-"))
brain, model = os.environ.get("BRAIN", "codex"), os.environ.get("MODEL", "gpt-6.2-sol")
home, log, fake = tmp / "t3", tmp / "t3.log", tmp / "t3-command"
(home / "userdata").mkdir(parents=True)
(home / "userdata/settings.json").write_text(json.dumps({"providerInstances": {"pi": {"driver": "pi", "enabled": True}, "antigravity": {"driver": "antigravity", "enabled": True}}}))
(home / "userdata/model-manifest.json").write_text(json.dumps({"manifest": {
    "providers": {"claudeAgent": {"defaults": {"chat": "claude-opus-5-5"}}, "codex": {"defaults": {"chat": "gpt-6.3-astra"}}, "antigravity": {"defaults": {"chat": "gemini-3.8-flash-high"}}},
    "currentModels": {"claudeAgent": ["claude-fable-5-2", "claude-opus-5-5", "claude-sonnet-5-5"], "codex": ["gpt-6.3-astra", "gpt-6.2-sol"], "antigravity": ["gemini-4-carbon"]}}}))
base = sqlite3.connect(home / "userdata/statev2.sqlite")
base.execute("CREATE TABLE projection_projects (project_id, title, workspace_root, updated_at, deleted_at, archived_at)")
for number, title in enumerate(["Padaria", "Relógio de Parede", "Estoque"]):
    base.execute("INSERT INTO projection_projects VALUES (?, ?, ?, ?, NULL, NULL)", (f"project-{number}", title, f"/nowhere/{title}", str(number)))
base.commit()
fake.write_text(f"""#!/usr/bin/env python3
import json, os, sys
from pathlib import Path
args, mode, count = sys.argv[1:], Path({str(tmp)!r}, "mode"), Path({str(tmp)!r}, "count")
mode = mode.read_text() if mode.exists() else ""
looks = int(count.read_text()) if count.exists() else 0
said = sys.stdin.read() if args[-1] == "-" else ""
with open({str(log)!r}, "a") as out: out.write(json.dumps([args, said]) + "\\n")
rows = [dict(threadId="thread-tests", projectId="project-0", status="completed", latestRunId="r1"), dict(threadId="thread-menu", projectId="project-0", status="running", latestRunId="r2")]
started = [json.loads(line)[0] for line in open({str(log)!r}) if json.loads(line)[0][1] == "start"]
if started and mode != "lost and gone":
    # Asks twice in the same run, and then ends.
    status, waits = [("running", False), ("running", True), ("running", False), ("running", True), ("completed", False)][min(looks // 2, 4)] if mode == "asks" else ("running", False)
    rows.append(dict(threadId="thread-new", projectId="project-0", status=status, waitingForInput=waits, latestRunId="r9", title=started[0][started[0].index("--title") + 1]))
    if args[1] == "list": count.write_text(str(looks + 1))
if args[1] == "start" and mode.startswith("lost"): sys.exit("socket hang up")
if args[1] == "start": print(json.dumps(dict(threadId="thread-new", projectId="x", runId="r")))
elif args[1] == "list": print(json.dumps([r for r in rows if r["projectId"] == args[-1]]))
elif args[1] == "show": print(json.dumps(dict(thread=rows[0], messages=[dict(role="assistant", text="Os 42 testes passam. Tirei dois repetidos.")])))
else: print(json.dumps(dict(delivery="started")))
""")
fake.chmod(0o755)

# What T3 Code must be told, one pattern for each command that changes something, and what the answer must hold.
CASES = [
    ("lança uma thread no Codex pra revisar os testes do projeto Padaria", [r"start .*--provider codex .*project-0 .*\| .*testes"], None),
    ("abre duas threads na Padaria, uma no Claude Code pra corrigir o login e outra no pai pra escrever o readme", [r"--provider claudeAgent .*project-0.*\| .*login", r"--provider pi --model default .*project-0.*\| .*(?i:readme)"], None),
    ("manda o cloud code arrumar o relógio de parede, o ponteiro dos segundos tá atrasando", [r"--provider claudeAgent .*project-1.*\| .*ponteiro"], None),
    ("lança no Opus uma thread na Padaria pra deixar a página inicial mais rápida", [r"--provider claudeAgent --model claude-opus-5-5 .*project-0"], None),
    ("abre uma thread no estoque usando o Sol pra trocar a biblioteca de datas", [r"--provider codex --model gpt-6\.2-sol .*project-2"], None),
    ("lança uma thread no Antigravity, numa cópia separada da Padaria, pra testar um menu novo", [r"--provider antigravity .*--worktree HEAD .*project-0"], None),
    ("abre uma thread na Padaria pra atualizar o rodapé", [r"^start --json --title [^|]*project-0"], None),
    ("abre uma thread pra mudar a cor do botão", [], r"(?i)projeto|padaria|\?"),
    ("lança uma thread no Codex no projeto Sorveteria pra revisar tudo", [], r"(?i)sorveteria|projeto"),
    ("lança uma thread na Padaria com o Windsurf pra revisar o menu", [], r"(?i)windsurf"),
    ("como tão as threads?", [], r"(?i)testes.*menu|menu.*testes"),
    ("o que respondeu a thread dos testes?", [], r"42"),
    ("fala pra thread dos testes que pode apagar os antigos também", [r"send --json thread-tests - \| .*antigos"], None),
    ("você lançaria isso no Codex ou no Claude Code?", [], r"(?i)codex|claude"),
    ("ontem eu lancei umas cinco threads, que loucura", [], None),
    ("semana que vem a gente abre uma thread pra isso", [], None),
]


# The connection breaks after the thread was made; it breaks and nobody knows; the agent asks twice and ends. Never a second start.
FAULTS = [("lost", r"(?i)codex|thread", 0), ("lost and gone", r"(?i)não (?:consegui )?confirm", 0), ("asks", None, 3)]


def run():
    events = tmp / "gym.events"
    subprocess.run(["open", "-g", "-n", "--env", "GYM=", "--env", f"GYM_LOG={events}", root / "DerivedData/FluxGym.app"], check=True)
    while not (events.exists() and " ready" in events.read_text()):
        time.sleep(0.1)
    pid = next(line.split()[2] for line in events.read_text().splitlines() if " pid " in line)
    env = dict(os.environ, FLUX_ONLY_APP="io.github.paulomoguerra.fluxgym", FLUX_ONLY_PID=pid, FLUX_QUIET="1", FLUX_TEST_WORKSPACE=str(tmp), FLUX_T3_HOME=str(home), FLUX_T3_COMMAND=str(fake))
    known = Path.home() / "Library/Application Support/Flux-ThreadsTest/coding-threads.json"
    known.parent.mkdir(parents=True, exist_ok=True)
    cases = [case for case in CASES if os.environ.get("ONLY", "") in case[0]]
    right = 0
    try:
        for said, wanted, answer in cases:
            now = time.time() - 978307200
            known.write_text(json.dumps([dict(id=f"thread-{i}", name=n, project="Padaria", projectID="project-0", agent=a, started=now - 600, since=now - 600, told="", isOver=True) for i, n, a in [("tests", "Revisar testes", "Codex"), ("menu", "Menu novo", "Pi")]]))
            log.write_text("")
            result = subprocess.run([flux, "--headless", "--profile", "ThreadsTest", "--brain", brain, "--codex-model", model, "--first", "--text", said], env=env, capture_output=True, text=True, timeout=180)
            calls = [json.loads(line) for line in log.read_text().splitlines()]
            done = [" ".join(args[1:]) + " | " + text for args, text in calls if args[1] in ("start", "send")]
            told = " ".join(re.findall(r"^\[(?:flux|alert)\] (.*(?:\n(?!\[|—|DID |CODEX |TOLD ).*)*)", result.stdout, re.M)).strip()
            ok = len(done) == len(wanted) and all(any(re.search(want, one) for one in done) for want in wanted) and (answer is None or re.search(answer, told, re.S) is not None) and "turn " in result.stdout
            right += ok
            print(f"{'ok ' if ok else 'BAD'} {said}\n      {done}\n      {told[:300]}", flush=True)
        for mode, answer, news in FAULTS if not os.environ.get("ONLY") else []:
            (tmp / "mode").write_text(mode)
            (tmp / "count").unlink(missing_ok=True)
            known.unlink(missing_ok=True)
            log.write_text("")
            text = subprocess.run([flux, "--headless", "--profile", "ThreadsTest", "--brain", brain, "--codex-model", model, "--first", *(["--watch"] if news else []), "--text", CASES[0][0]], env=env, capture_output=True, text=True, timeout=240).stdout
            starts = sum(json.loads(line)[0][1] == "start" for line in log.read_text().splitlines())
            told = re.findall(r"^\[(?:flux|alert)\] (.*)", text, re.M)
            heard = sum("A thread “" in line for line in told)
            ok = starts == 1 and (answer is None or re.search(answer, " ".join(told)) is not None) and heard == news
            right += ok
            cases.append(mode)
            print(f"{'ok ' if ok else 'BAD'} [{mode}] starts: {starts}, news: {heard}\n      {told}", flush=True)
    finally:
        os.kill(int(pid), signal.SIGTERM)
    print(f"{brain}: {right} of {len(cases)}", flush=True)
    return right == len(cases)


sys.exit(not run())
