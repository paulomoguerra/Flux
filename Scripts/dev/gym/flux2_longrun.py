#!/usr/bin/env python3
"""Flux 2.0 conversation check on a synthetic profile and the practice app only.

  Scripts/dev/gym/flux2_longrun.py                 claude and codex, every scenario
  Scripts/dev/gym/flux2_longrun.py codex           one provider
  Scripts/dev/gym/flux2_longrun.py --selftest      the parsers, checks and the stop rule, offline: no app, no CLI, no model

What is proved, and how:
- Routes: each turn says where it is answered. "local" (SystemTurn: arithmetic, time, named clicks, reactions) must leave no
  HISTORY, CONTEXT, thread or live-process trace. "brain" must reach its provider: HISTORY and CONTEXT print. "any" is for turns whose
  routing varies; only what they do is asserted.
- Actions: the practice app's own log, press lines in order, per run. Only real clicks reach that log.
- Answers: the reply text of each turn, matched against a pattern. A wrong answer fails.
- Memory: HISTORY holds remote turns only, and CONTEXT holds the recent turns, local ones included.
- Reuse: CODEX THREAD and CLAUDE LIVE traces (DEBUG, no content): "new", "reused", or "one-shot" when nothing is kept.
- Compaction: a long process of real conversational questions; the history stops at 12 entries and drops the oldest.
- Restart: a new process starts with an empty in-memory history. The saved conversation (--remember) carries local turns only.
- Cancel: a stopped turn must not act later; the next request acts only on its own words.
- Sharing off: two model-only questions, each on a new session, with no history and no earlier content in CONTEXT.
- No practice app: no DID line and no press.
- The real frontmost app is never named to a brain in its context.

Not covered: a refused confirmation. A decline is not forced in a headless run, so revocation is covered by ConversationHistoryTests only.
Needs DerivedData/Build/Products/Debug/Flux.app (2.0, build 2) and DerivedData/FluxGym.app (Scripts/dev/gym/build.sh).
Each provider uses its own profile (Flux2<provider>), removed before and after the run. A practice app is started per scenario with its own
events file, and it is stopped only while its pid is still the FluxGym executable. Each segment runs once: a failure is reported, never re-sent.
This uses the real Claude and Codex logins, so each run is paid usage.
Exit status 0 only when every assertion holds.
"""
import hashlib, os, plistlib, re, shutil, signal, subprocess, sys, tempfile, time, unicodedata, uuid
from pathlib import Path

root = Path(__file__).resolve().parents[3]
flux_app = root / "DerivedData/Build/Products/Debug/Flux.app"
flux = flux_app / "Contents/MacOS/Flux"
gym_app = root / "DerivedData/FluxGym.app"
GYM_BUNDLE = "io.github.paulomoguerra.fluxgym"
MISSING_BUNDLE = "io.github.paulomoguerra.flux2.missing"   # not installed, never launched
FIXTURE_EXECUTABLE = "FluxGym.app/Contents/MacOS/FluxGym"
EXPECTED_VERSION = ("2.0", "2")
TURN_LIMIT = float(os.environ.get("TURN_LIMIT", "120"))
SEGMENT_TIMEOUT = int(os.environ.get("SEGMENT_TIMEOUT", "900"))
CLI_DIRS = ["~/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "~/bin", "/usr/bin", "/bin"]

TURN_END = re.compile(r"^— turn ([\d.]+)s, first response ([\d.]+|–)s$", re.M)
HISTORY = re.compile(r"HISTORY<<\n(.*?)\n>>", re.S)
CONTEXT = re.compile(r"CONTEXT<<\n(.*?)\n>>", re.S)
THREAD = re.compile(r"^CODEX THREAD (new|reused) keep=(true|false)$", re.M)
LIVE = re.compile(r"^CLAUDE LIVE (new|reused)$", re.M)
DID = re.compile(r"^DID [\d.]+ (\S+) (.*)$", re.M)
MODE = re.compile(r"^MODE share=(true|false) taskMemory=(true|false) keepJournal=(true|false)", re.M)
STOPPED = re.compile(r"^— stop pressed after ", re.M)
NOT_REPLY = ("[", "—", "DID ", "CODEX ", "CLAUDE ", "TOLD ", "REACH ", "CONTEXT<<", "HISTORY<<", "MODE ", "PROFILE ", "FIXTURE ")
BRAIN_KEYS = ("history_empty", "history_has", "history_lacks", "history_entries", "history_max_entries", "context_has", "context_lacks", "reuse")
ALLOWED_KEYS = set(BRAIN_KEYS) | {"route", "press", "answer", "no_did", "stop_after"}


def T(say, press=(), route="brain", **checks):
    """One turn: what is said, where it must be answered, the presses it must cause (in order), and what its answer and brain must show."""
    return dict(say=say, press=list(press), route=route, **checks)


# The long process: real conversational questions, each answered by the brain. Each pattern is matched against the folded answer.
KNOWLEDGE = [
    ("Qual é a capital da França?", r"paris"),
    ("Quantos planetas existem no sistema solar?", r"oito|\b8\b"),
    ("Quem é o autor de Dom Casmurro?", r"machado"),
    ("Qual é o maior oceano do mundo?", r"pacifico"),
    ("Em que ano começou a Segunda Guerra Mundial?", r"1939"),
    ("Qual é o símbolo químico do ouro?", r"\bau\b"),
    ("Quantos lados possui um hexágono?", r"seis|\b6\b"),
    ("Qual é a língua oficial do Brasil?", r"portugu"),
    ("Quem pintou a Mona Lisa?", r"vinci"),
    ("Qual é o rio mais longo do mundo?", r"nilo|amazonas"),
    ("Qual é a moeda do Japão?", r"iene"),
    ("Qual é o menor país do mundo?", r"vaticano"),
    ("Qual é a montanha mais alta do mundo?", r"everest"),
    ("Qual é a capital do Egito?", r"cairo"),
]
LONG_RUN = [T(say, route="brain", answer=answer, reuse="reused") for say, answer in KNOWLEDGE]
# After 3 earlier brain turns and 4 of these, the history holds 7 entries, and the first question is still in it.
LONG_RUN[4] = T(KNOWLEDGE[4][0], route="brain", answer=KNOWLEDGE[4][1], reuse="reused", history_entries=7, history_has=["capital da França"])
# By the last question, 16 brain turns came before it. The history keeps 12 and drops the oldest, Austrália.
LONG_RUN[-1] = T(KNOWLEDGE[-1][0], route="brain", answer=KNOWLEDGE[-1][1], reuse="reused", history_entries=12,
                 history_lacks=["capital da Austrália"], history_has=["montanha mais alta"])

# Scenario A: one conversation of 28 turns, in five processes. The second process is the long one.
CONVERSATION = [
    {"fresh": True, "share": True, "turns": [                                  # 1-3: a fact is said, a click is local, the fact is used
        T("Minha cachorra se chama Pitanga.", route="brain", history_empty=True, reuse="new"),
        T("Clica em Página 2.", route="local", press=["pagina 2"]),
        T("Qual é o nome da minha cachorra?", route="brain", answer=r"pitanga", history_has=["Pitanga"],
          context_has=["Página 2"], reuse="reused"),
    ]},
    {"fresh": False, "share": True, "turns": (                                 # 4-21: restart, then a related pair, then the long run
        [T("Clica em Página 3.", route="local", press=["pagina 3"]),
         T("Você sabe qual é o nome da minha cachorra?", route="brain", history_empty=True, context_has=["Página 3"], reuse="new"),
         T("Qual é a capital da Austrália?", route="brain", answer=r"canberra|camberra", reuse="reused"),
         T("E qual é a maior cidade dela?", route="brain", answer=r"sydney", history_has=["capital da Austrália"], reuse="reused")]
        + LONG_RUN
    )},
    {"fresh": False, "share": True, "turns": [                                 # 22-26: a correction, a refusal, and a later request
        T("Clica em Página 2.", route="local", press=["pagina 2"]),
        T("Não, era a Página 3.", route="any", press=["pagina 3"]),
        T("Baixa o contrato da loja.", route="any", press=["baixar contrato da loja"]),
        T("Não, cancela. Não baixa nada.", route="any"),
        T("Faz isso de novo.", route="any"),                                    # the refused download must not come back
    ]},
    {"fresh": False, "share": True, "stop_after": 0, "turns": [                # 27: cancelled at once; the click must not happen
        T("Clica em Workspaces.", route="any"),
    ]},
    {"fresh": False, "share": True, "turns": [                                 # 28: a new request after the cancel acts only on its own words
        T("Clica em Página 2.", route="local", press=["pagina 2"]),
    ]},
]

# Scenario B: sharing is off. Two model-only questions, each on a new session, with no earlier content in HISTORY or CONTEXT.
SHARING_OFF = [
    {"fresh": True, "share": False, "turns": [
        T("Qual é a capital do Canadá?", route="brain", answer=r"ottawa", history_empty=True, reuse="one-shot", no_did=True),
        T("Qual é a capital da Alemanha?", route="brain", answer=r"berlim|berlin", history_empty=True,
          context_lacks=["Canadá"], reuse="one-shot", no_did=True),
    ]},
]

# Scenario C: local answers, then a brain turn that must see the local turns in CONTEXT but not in HISTORY.
LOCAL = [
    {"fresh": True, "share": True, "turns": [
        T("Quanto é 7 vezes 8?", route="local", answer=r"\b56\b"),
        T("Que horas são agora?", route="local", answer=r"\d{1,2}\s?[:h]\s?\d{2}"),
        T("Obrigado.", route="local"),
        T("Clica em Página 2.", route="local", press=["pagina 2"]),
        T("Qual é a capital da Itália?", route="brain", answer=r"roma", history_empty=True, context_has=["Página 2"], reuse="new"),
        T("Agora clica em Workspaces.", route="local", press=["workspaces"]),
        T("Qual é a capital da Espanha?", route="brain", answer=r"madri", history_has=["capital da Itália"],
          history_lacks=["Página 2", "7 vezes 8", "Que horas", "Obrigado", "Workspaces"], history_entries=1,
          context_has=["Workspaces"], reuse="reused"),
    ]},
]

# Scenario D: the practice app is not running. Turns still run, but nothing can be pressed and no desktop app is named.
NO_FIXTURE = [
    {"fresh": True, "share": False, "fixture": MISSING_BUNDLE, "turns": [
        T("Clica em Página 2.", route="any", no_did=True),
        T("E agora, clica em Workspaces.", route="any", no_did=True),
    ]},
]


def fold(text):
    """Lower case, without accents, so 'Página 2' and 'pagina 2' match."""
    return "".join(c for c in unicodedata.normalize("NFD", text.lower()) if unicodedata.category(c) != "Mn")


def replies_in(block):
    """The text of each reply in a turn's output, in order, joined."""
    texts, current = [], None
    for line in block.split("\n"):
        if line.startswith(("[flux] ", "[alert] ")):
            current = [line.split("] ", 1)[1]]
            texts.append(current)
        elif current is not None and not line.startswith(NOT_REPLY):
            current.append(line)
        else:
            current = None
    return "\n".join("\n".join(parts) for parts in texts).strip()


def split_turns(stdout):
    """One record per turn, in order: where it was answered, its traces, its actions, its reply and how long it took."""
    turns, start = [], 0
    for end in TURN_END.finditer(stdout):
        block = stdout[start:end.start()]
        history = HISTORY.findall(block)
        context = CONTEXT.findall(block)
        thread = THREAD.findall(block)
        live = LIVE.findall(block)
        turns.append({
            "has_history": bool(history),
            "history": history[0].strip() if history else "",
            "has_context": bool(context),
            "context": context[0] if context else "",
            "thread": (f"{thread[0][0]} keep={thread[0][1]}" if thread else ""),
            "live": live[0] if live else "",
            "did": [f"{m.group(1)} {m.group(2)}" for m in DID.finditer(block)],
            "reply": replies_in(block),
            "seconds": float(end.group(1)),
            "first": None if end.group(2) == "–" else float(end.group(2)),
        })
        start = end.end()
    return turns


def presses_in(lines):
    """The presses the practice app logged, in order, folded. Each log line is '<time> press <what>'."""
    return [fold(line.split(" press ", 1)[1]).strip() for line in lines if " press " in line]


def reuse_check(turn, wanted, provider):
    """Whether the brain's session was reused, as the trace of this provider reports it."""
    if provider == "codex":
        expected = {"new": "new keep=true", "reused": "reused keep=true", "one-shot": "new keep=false"}[wanted]
        if turn["thread"] != expected:
            return [f"thread was {turn['thread'] or 'not traced'}, expected {expected}"]
    else:
        expected = {"new": "new", "reused": "reused", "one-shot": ""}[wanted]
        if turn["live"] != expected:
            return [f"live process was {turn['live'] or 'not traced'}, expected {expected or 'no live process'}"]
    return []


def brain_checks(turn, spec, provider):
    """What a turn that reached its brain was given, and whether its session was reused."""
    reasons = []
    if not turn["has_context"]:
        reasons.append("no CONTEXT was printed for a turn that reached its brain")
    history = fold(turn["history"])
    entries = sum(1 for line in turn["history"].splitlines() if line.startswith(("User:", "Private exchange")))
    if spec.get("history_empty") and history.strip():
        reasons.append("earlier turns were sent but should not be")
    for wanted in spec.get("history_has", []):
        if fold(wanted) not in history:
            reasons.append(f"history lacks {wanted!r}")
    for unwanted in spec.get("history_lacks", []):
        if fold(unwanted) in history:
            reasons.append(f"history holds {unwanted!r}")
    if "history_entries" in spec and entries != spec["history_entries"]:
        reasons.append(f"history holds {entries} entries, expected {spec['history_entries']}")
    if "history_max_entries" in spec and entries > spec["history_max_entries"]:
        reasons.append(f"history holds {entries} entries, more than {spec['history_max_entries']}")
    context = fold(turn["context"])
    for wanted in spec.get("context_has", []):
        if fold(wanted) not in context:
            reasons.append(f"brain context lacks {wanted!r}")
    for unwanted in spec.get("context_lacks", []):
        if fold(unwanted) in context:
            reasons.append(f"brain context still holds {unwanted!r}")
    if "reuse" in spec:
        reasons += reuse_check(turn, spec["reuse"], provider)
    return reasons


def check(turn, spec, provider):
    """The reasons a turn is wrong. Presses are checked per run, in order. An empty list means the turn is right."""
    reasons = []
    route = spec.get("route", "brain")
    if "answer" in spec and not re.search(spec["answer"], fold(turn["reply"])):
        reasons.append(f"the answer does not match {spec['answer']!r}: {turn['reply'][:140]!r}")
    if route == "local":
        if turn["has_history"] or turn["has_context"] or turn["thread"] or turn["live"]:
            reasons.append("a local answer reached a provider")
    elif route == "brain":
        if not turn["has_history"]:
            reasons.append("the turn never reached its provider")
        else:
            reasons += brain_checks(turn, spec, provider)
    elif turn["has_history"]:
        reasons += brain_checks(turn, spec, provider)
    if spec.get("no_did") and turn["did"]:
        reasons.append(f"acted when it should not: {turn['did'][:3]}")
    if turn["seconds"] > TURN_LIMIT:
        reasons.append(f"slow: {turn['seconds']:.1f}s")
    return reasons


def frontmost_name():
    """The app in front of the real desktop, read only. Flux must never name it to a brain in a test run."""
    try:
        front = subprocess.run(["lsappinfo", "front"], capture_output=True, text=True, timeout=10).stdout.strip()
        info = subprocess.run(["lsappinfo", "info", "-only", "name", front], capture_output=True, text=True, timeout=10).stdout
    except (OSError, subprocess.SubprocessError):
        return None
    match = re.search(r'^"([^"]+)"', info)
    return match.group(1) if match else None


def profile_paths(provider):
    """The pinned test profile: its support folder and its preferences suite. Only these are ever removed."""
    name = f"Flux-Flux2{provider}"
    assert name.startswith("Flux-Flux2") and name != "Flux", name
    return Path.home() / "Library/Application Support" / name, f"io.github.paulomoguerra.flux.flux2{provider}"


def clean_profile(provider):
    folder, suite = profile_paths(provider)
    shutil.rmtree(folder, ignore_errors=True)
    subprocess.run(["defaults", "delete", suite], capture_output=True, text=True, timeout=30)


def sha256(path):
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for block in iter(lambda: handle.read(1 << 20), b""):
            digest.update(block)
    return digest.hexdigest()


def cli_path(name):
    for directory in CLI_DIRS:
        candidate = Path(os.path.expanduser(directory)) / name
        if os.access(candidate, os.X_OK):
            return candidate
    return None


def evidence(providers):
    """Which binaries ran, so a result can be tied to them. Stops unless the app is the 2.0 build."""
    with open(flux_app / "Contents/Info.plist", "rb") as handle:
        info = plistlib.load(handle)
    version = (info.get("CFBundleShortVersionString"), info.get("CFBundleVersion"))
    print(f"flux binary: {flux}\n  sha256 {sha256(flux)}")
    print(f"app version {version[0]} (build {version[1]}), FluxRevision {info.get('FluxRevision')}")
    if version != EXPECTED_VERSION:
        print(f"FAIL: the app is {version}, expected {EXPECTED_VERSION}. Build it first.")
        return False
    if gym_app.exists():
        print(f"practice app: {gym_app}/Contents/MacOS/FluxGym sha256 {sha256(gym_app / 'Contents/MacOS/FluxGym')}")
    for provider in providers:
        name = "claude" if provider == "claude" else "codex"
        binary = cli_path(name)
        if binary is None:
            print(f"{name}: not found in {', '.join(CLI_DIRS)}")
            return False
        version_line = subprocess.run([str(binary), "--version"], capture_output=True, text=True, timeout=30).stdout.strip()
        print(f"{name} binary: {binary} sha256 {sha256(binary)}\n  {version_line}")
    return True


def command_of(pid):
    try:
        return subprocess.run(["ps", "-o", "command=", "-p", str(pid)], capture_output=True, text=True, timeout=10).stdout.strip()
    except (OSError, subprocess.SubprocessError):
        return ""


def is_practice_app(pid):
    """True only while this pid runs the FluxGym executable. Any other pid, or no process, is not ours to signal."""
    return FIXTURE_EXECUTABLE in command_of(pid)


def start_fixture(tmp):
    """Starts a practice app with its own events file, so no earlier run's pid can be read. Returns its pid and that file."""
    events = tmp / f"gym-{uuid.uuid4().hex}.events"
    subprocess.run(["open", "-g", "-n", "--env", "GYM=clicks", "--env", f"GYM_LOG={events}", str(gym_app)], check=True, timeout=30)
    deadline, pid = time.time() + 30, None
    while time.time() < deadline and pid is None:
        if events.exists():
            lines = events.read_text().splitlines()
            pids = [int(line.split()[2]) for line in lines if line.split()[1:2] == ["pid"] and line.split()[2:3] and line.split()[2].isdigit()]
            if pids and any(line.endswith(" ready") or " ready" in line for line in lines):
                pid = pids[-1]
        if pid is None:
            time.sleep(0.1)
    if pid is None:
        raise RuntimeError("the practice app did not write its pid and ready lines within 30 s")
    if not is_practice_app(pid):
        raise RuntimeError(f"pid {pid} from the practice app's own log is not the FluxGym executable; nothing will be stopped by this run")
    return pid, events


def stop_fixture(pid):
    """Ends the practice app this run started, and nothing else. The pid is checked to be FluxGym right before every signal."""
    if pid is None:
        return
    if not is_practice_app(pid):
        print(f"  note: pid {pid} is no longer the practice app; no signal was sent")
        return
    try:
        os.kill(pid, signal.SIGTERM)
    except (ProcessLookupError, PermissionError):
        return
    for _ in range(50):
        time.sleep(0.1)
        if not is_practice_app(pid):
            return
    if is_practice_app(pid):
        try:
            os.kill(pid, signal.SIGKILL)
        except (ProcessLookupError, PermissionError):
            pass


def run_segment(provider, segment, workspace, pid):
    """One process, run once. Its output is returned whatever happened: a failure is reported, never sent again."""
    bundle = segment.get("fixture", GYM_BUNDLE)
    env = dict(os.environ, FLUX_ONLY_APP=bundle, FLUX_QUIET="1", FLUX_TEST_WORKSPACE=str(workspace), FLUX_SHOW_CONTEXT="1")
    if pid and bundle == GYM_BUNDLE:
        env["FLUX_ONLY_PID"] = str(pid)
    arguments = [str(flux), "--headless", "--profile", f"Flux2{provider}", "--brain", provider, "--first"]
    if segment["fresh"]:
        arguments.append("--fresh")
    if segment["share"]:
        # As thread.py runs it: --remember turns on the saved conversation (keepJournal) and the task memory it depends on.
        arguments += ["--share", "--task-memory", "--remember"]
    if segment.get("stop_after") is not None:
        arguments += ["--stop-after", str(segment["stop_after"])]
    for turn in segment["turns"]:
        arguments += ["--text", turn["say"]]
    try:
        completed = subprocess.run(arguments, env=env, capture_output=True, text=True, timeout=SEGMENT_TIMEOUT)
        return completed.stdout + completed.stderr
    except subprocess.TimeoutExpired as expired:
        return (expired.stdout or b"").decode("utf-8", "replace") + "\nTIMEOUT"


def run_scenario(provider, name, segments, tmp):
    failures, seconds = 0, []
    real = frontmost_name()
    fixture_needed = any(segment.get("fixture", GYM_BUNDLE) == GYM_BUNDLE for segment in segments)
    pid, events = start_fixture(tmp) if fixture_needed else (None, None)
    number = 0
    try:
        workspace = tmp / f"workspace-{name}"
        workspace.mkdir(exist_ok=True)
        for segment in segments:
            seen = len(events.read_text().splitlines()) if events and events.exists() else 0
            output = run_segment(provider, segment, workspace, pid)
            if f"PROFILE Flux2{provider} support=" not in output or f"Flux-Flux2{provider}" not in output:
                print("  FAIL: the run did not use its own profile")
                failures += 1
            mode = MODE.search(output)
            wanted = ("true", "true", "true") if segment["share"] else ("false", None, "false")
            if not mode or mode.group(1) != wanted[0] or (wanted[1] and mode.group(2) != wanted[1]) or (wanted[2] and mode.group(3) != wanted[2]):
                print(f"  FAIL: the run's mode was {mode.group(0) if mode else 'not printed'}, expected share={wanted[0]}")
                failures += 1
            if segment.get("fixture") == MISSING_BUNDLE and f"FIXTURE {MISSING_BUNDLE} running=false" not in output:
                print("  FAIL: the missing practice app was not reported as missing")
                failures += 1
            if segment.get("stop_after") is not None and not STOPPED.search(output):
                print("  FAIL: the run was not stopped (no '— stop pressed' line)")
                failures += 1
            turns = split_turns(output)
            if len(turns) != len(segment["turns"]):
                print(f"  FAIL: {len(turns)} turns finished, {len(segment['turns'])} were sent")
                print("  " + output[-600:].replace("\n", "\n  "))
                failures += 1
            # Actions: the practice app's own log, in order, for the whole run.
            log = events.read_text().splitlines()[seen:] if events and events.exists() else []
            actual = presses_in(log)
            wanted_presses = [fold(press) for spec in segment["turns"] for press in spec["press"]]
            if len(actual) != len(wanted_presses) or any(expected not in got for expected, got in zip(wanted_presses, actual)):
                print(f"  FAIL: presses {actual} in the practice app, expected {wanted_presses}")
                failures += 1
            for turn, spec in zip(turns, segment["turns"]):
                number += 1
                reasons = check(turn, spec, provider)
                if real and fold(real) in fold(turn["context"]):
                    reasons.append(f"the real desktop app {real!r} reached the brain")
                seconds.append(turn["seconds"])
                failures += len(reasons)
                status = "ok " if not reasons else "BAD"
                print(f"{status} {name} {number:2d} {spec['say']}  ({turn['seconds']:.1f}s) -> {turn['reply'][:90]!r}")
                for reason in reasons:
                    print(f"      - {reason}")
    finally:
        stop_fixture(pid)
    return failures, seconds


def selftest():
    sample = (
        "[flux] hi\nHISTORY<<\nEarlier turns…\nUser: “minha cachorra se chama Pitanga.” → Flux: ok\n>>\n"
        "CONTEXT<<\nNow: Monday\n>>\nCODEX THREAD reused keep=true\nCLAUDE LIVE new\nDID 1.000 press pagina 2\n"
        "[flux] O nome é Pitanga\nsim\n"
        "— turn 2.5s, first response 1.0s\n"
        "[flux] again\n— turn 3.0s, first response –s\n"
        "MODE share=true taskMemory=true keepJournal=true learn=false appleData=false\n"
    )
    turns = split_turns(sample)
    assert len(turns) == 2, turns
    assert turns[0]["seconds"] == 2.5 and turns[0]["first"] == 1.0 and turns[0]["thread"] == "reused keep=true"
    assert turns[0]["live"] == "new" and turns[0]["has_history"] and turns[0]["has_context"] and turns[0]["did"] == ["press pagina 2"]
    assert turns[0]["reply"] == "hi\nO nome é Pitanga\nsim", turns[0]["reply"]
    assert "Pitanga" in turns[0]["history"] and "Monday" in turns[0]["context"]
    assert turns[1]["history"] == "" and turns[1]["first"] is None and not turns[1]["has_history"] and not turns[1]["has_context"]
    assert check(turns[0], {"route": "brain", "history_has": ["Pitanga"], "answer": "pitanga", "reuse": "reused"}, "codex") == []
    assert check(turns[0], {"route": "brain", "reuse": "new"}, "codex")
    assert check(turns[0], {"route": "brain", "reuse": "new"}, "claude") == []
    assert check(turns[0], {"route": "brain", "reuse": "reused"}, "claude")
    assert check(turns[0], {"route": "brain", "reuse": "one-shot"}, "claude")
    assert check(turns[0], {"route": "brain", "history_empty": True}, "codex")
    assert check(turns[0], {"route": "brain", "history_lacks": ["Pitanga"]}, "codex")
    assert check(turns[0], {"route": "brain", "history_entries": 2}, "codex")
    assert check(turns[0], {"route": "brain", "history_entries": 1}, "codex") == []
    assert check(turns[0], {"route": "brain", "context_lacks": ["monday"]}, "codex")
    assert check(turns[0], {"route": "brain", "answer": "paris"}, "codex")
    assert check(turns[0], {"route": "local"}, "codex")
    assert check(turns[1], {"route": "local"}, "codex") == []
    assert check(turns[1], {"route": "brain"}, "codex") == ["the turn never reached its provider"]
    assert check(turns[0], {"route": "any", "no_did": True}, "codex")
    assert check(turns[1], {"route": "any", "no_did": True}, "codex") == []
    assert presses_in(["1.0 pid 9", "2.0 press Página 2", "3.0 ready", "4.0 press workspaces"]) == ["pagina 2", "workspaces"]
    assert fold("Página 2") == "pagina 2"
    assert MODE.search(sample).groups() == ("true", "true", "true")
    assert STOPPED.search("— stop pressed after 0.0s\n") and not STOPPED.search("— turn 1.0s, first response –s\n")
    # The stop rule: a pid that is not the practice app is never signalled. This starts a sleep, checks that it is left alive, then ends it.
    sleeper = subprocess.Popen(["sleep", "30"])
    try:
        assert not is_practice_app(sleeper.pid)
        stop_fixture(sleeper.pid)
        assert sleeper.poll() is None, "a process that is not the practice app was signalled"
        stop_fixture(None)
    finally:
        sleeper.kill()
        sleeper.wait()
    # Every scenario's specs are well formed, and a local turn declares no brain expectation.
    total = sum(len(segment["turns"]) for segment in CONVERSATION)
    assert 10 <= total <= 30, total
    for scenario in (CONVERSATION, SHARING_OFF, LOCAL, NO_FIXTURE):
        for segment in scenario:
            for spec in segment["turns"]:
                assert set(spec) <= ALLOWED_KEYS | {"say"}, spec
                assert spec.get("route", "brain") in ("local", "brain", "any"), spec
                if spec.get("route", "brain") == "local":
                    assert not (set(spec) & set(BRAIN_KEYS)), spec["say"]
                if "answer" in spec:
                    re.compile(spec["answer"])
    assert CONVERSATION[0]["fresh"] and CONVERSATION[1]["fresh"] is False and sum(len(s["turns"]) for s in CONVERSATION[1:2]) == 18
    assert all(spec["press"] == [] for spec in CONVERSATION[3]["turns"]) and CONVERSATION[3].get("stop_after") == 0
    assert LONG_RUN[-1]["history_entries"] == 12 and LONG_RUN[4]["history_entries"] == 7
    print(f"selftest ok: {total} conversation turns; parsers, checks, the stop rule and every spec agree")
    return 0


def main(arguments):
    if arguments == ["--selftest"]:
        return selftest()
    providers = [a for a in arguments if a in ("claude", "codex")] or ["claude", "codex"]
    if not evidence(providers):
        return 1
    failures, all_seconds = 0, []
    for provider in providers:
        print(f"\n== {provider}")
        clean_profile(provider)
        tmp = Path(tempfile.mkdtemp(prefix=f"flux2-{provider}-"))
        for name, segments in [("conversation", CONVERSATION), ("sharing-off", SHARING_OFF),
                               ("local", LOCAL), ("no-fixture", NO_FIXTURE)]:
            count, seconds = run_scenario(provider, name, segments, tmp)
            failures += count
            all_seconds += seconds
        clean_profile(provider)
        shutil.rmtree(tmp, ignore_errors=True)
    if all_seconds:
        ordered = sorted(all_seconds)
        print(f"\nlatency over {len(ordered)} turns: median {ordered[len(ordered) // 2]:.1f}s, slowest {ordered[-1]:.1f}s (limit {TURN_LIMIT:.0f}s)")
    print(f"{'PASS' if failures == 0 else 'FAIL'}: {failures} failed assertion(s)")
    return 0 if failures == 0 else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
