#!/usr/bin/env python3
"""Measures the time from the last spoken word to the first effect seen by the practice window, not to Flux's reply.

Synthetic Portuguese speech goes in through FLUX_MIC_FILES: no sound in the room, no real microphone. A Debug Flux is pinned
to the bundle AND the PID of a practice window opened for this run, with a throwaway profile, vault and workspace. Only models
on this Mac answer. Transcripts are never printed, and the raw logs are deleted unless --keep is given.

  Scripts/dev/gym/voice_latency.py --check      checks the builds and the speech files; opens nothing
  Scripts/dev/gym/voice_latency.py              one round, about a minute and a half
  Scripts/dev/gym/voice_latency.py --rounds 3   enough samples for the p95 to mean something

Exit code: 0 every command confirmed, 1 some failed, 2 nothing valid was measured.
"""
import argparse
import array
import difflib
import json
import math
import os
import plistlib
from pathlib import Path
import re
import shutil
import signal
import statistics
import subprocess
import sys
import tempfile
import time
import unicodedata
import uuid
import wave
from typing import List, NamedTuple, Optional

ROOT = Path(__file__).resolve().parents[3]
GYM = ROOT / "DerivedData/FluxGym.app"
GYM_BINARY = GYM / "Contents/MacOS/FluxGym"
GYM_BUNDLE = "io.github.paulomoguerra.fluxgym"
FLUX = ROOT / "DerivedData/Build/Products/Debug/Flux.app/Contents/MacOS/Flux"
FLUX_CODE = FLUX.with_name("Flux.debug.dylib")
MODELS = Path.home() / ".cache/huggingface/hub/mlx-audio"
RATE = 16_000
AUDIBLE = 0.01  # the same level Recorder.swift uses to find the last word


class Case(NamedTuple):
    say: str
    kind: str          # "once": exactly one event; "type": a text that grows; "up"/"down": the list moves; "none": nothing may happen
    effect: str = ""   # the first visible sign
    done: str = ""     # what proves it was the right thing, when that comes later


# Each effect differs from its neighbours', so a late one is never credited to the next command. The first scroll goes down.
CASES = [
    Case("Clica em salvar.", "once", r"press Salvar"),
    Case("Rola pra baixo.", "down"),
    Case("Vai para a aba enviados.", "once", r"tab Enviados"),
    Case("Amor, você pegou a chave do carro?", "none"),
    Case("Rola para cima.", "up"),
    Case("Clica em configurações.", "once", r"player settings"),
    Case("Escreve bom dia na mensagem.", "type", r"message \S.*", r"message bom dia\W*"),
    Case("Vai em favoritos.", "once", r"place Favoritos"),
    Case("No menu visualizar, clica em modo foco.", "once", r"menu Modo foco"),
    Case("Clica em anexar.", "once", r"press Anexar"),
]


class Event(NamedTuple):
    at: float
    what: str
    moved: int = 0   # for "scroll": how far since the last position


class Spoken(NamedTuple):
    ended: float
    heard: Optional[str]
    replied: bool


class Result(NamedTuple):
    say: str
    ok: bool
    reason: str
    first: Optional[float] = None   # last word -> first effect
    full: Optional[float] = None    # last word -> effect complete


class Unsafe(Exception):
    """The run cannot be trusted or must not go on."""


# Reading the logs and judging. No app is needed for anything in this part.

def gym_events(text: str) -> List[Event]:
    events, position = [], 0
    for line in text.splitlines():
        match = re.match(r"(\d+\.\d+) (.*)$", line)
        if not match:
            continue
        at, what = float(match[1]), match[2]
        if what == "ready" or what == "active" or what.startswith("pid "):
            continue
        if what.startswith("scroll "):
            y = int(float(what.split()[1]))
            moved, position = y - position, y
            if moved:
                events.append(Event(at, "scroll", moved))
            continue
        events.append(Event(at, what))
    return events


def flux_log(text: str):
    """Returns what was spoken, by file number, and the actions held back because they were outside the practice window."""
    spoken, held, current = {}, [], None
    for line in text.splitlines():
        if match := re.match(r"SAID (\d+\.\d+) (\d+)\.wav$", line):
            current = int(match[2])
            spoken[current] = Spoken(float(match[1]), None, False)
        elif match := re.match(r"DID (\d+\.\d+) (\w+)", line):
            held.append(Event(float(match[1]), match[2]))
        elif current is not None and (match := re.match(r"\d{1,2}:\d\d:\d\d(?:\s[AP]M)? \[(user|flux)\] (.*)$", line)):
            before = spoken[current]
            if match[1] == "user":
                spoken[current] = before._replace(heard=((before.heard or "") + " " + match[2]).strip())
            else:
                spoken[current] = before._replace(replied=True)
    return spoken, held


def words(text: str) -> str:
    plain = unicodedata.normalize("NFD", text.lower())
    return " ".join(re.findall(r"[a-z0-9]+", "".join(c for c in plain if not unicodedata.combining(c))))


def hearing(case: Case, spoken: Spoken) -> str:
    """Where a miss began, without repeating what was recognized."""
    if not spoken.heard:
        return "não reconheceu a fala"
    same = difflib.SequenceMatcher(None, words(case.say), words(spoken.heard)).ratio() >= 0.85
    return ("reconheceu a fala" if same else "reconheceu outra coisa") + (", respondeu" if spoken.replied else ", não respondeu")


def is_effect(case: Case, event: Event) -> bool:
    if case.kind in ("up", "down"):
        return event.what == "scroll" and (event.moved > 0) == (case.kind == "down")
    return bool(case.effect) and re.fullmatch(case.effect, event.what, re.I) is not None


def judge(cases, lengths, spoken, events, held) -> List[Result]:
    """`lengths` are the seconds from the start of each file to its last word: an effect belongs to whoever began speaking last."""
    results, late = [], set()
    starts = [spoken[i].ended - lengths[i] if i in spoken else None for i in range(len(cases))]
    for i, case in enumerate(cases):
        if i not in spoken:
            results.append(Result(case.say, False, "não chegou a ser falado"))
            continue
        ended = spoken[i].ended
        until = next((s for s in starts[i + 1:] if s is not None), math.inf)
        mine = [e for n, e in enumerate(events) if n not in late and starts[i] <= e.at < until]
        outside = [e for e in held if starts[i] <= e.at < until]
        hits = [e for e in mine if is_effect(case, e)]
        # Keystrokes come with typing and scrolling; they only matter when nothing at all should happen.
        stray = [e for e in mine if e not in hits and (case.kind == "none" or not e.what.startswith("key "))]
        proof = next((e for e in hits if not case.done or re.fullmatch(case.done, e.what, re.I)), None)
        first = hits[0].at - ended if hits else None
        full = proof.at - ended if proof else None
        if outside:
            reason = "tentou agir fora da janela (bloqueado)"
        elif case.kind == "none":
            reason = "agiu sem pedido" if stray else ""
        elif stray:
            reason = "efeito errado"
        elif not hits:
            following = next((n for n, e in enumerate(events) if e.at >= until and is_effect(case, e)), None)
            rivals = any(other.kind == case.kind and other.effect == case.effect for other in cases[i + 1:])
            if following is not None and not rivals:
                late.add(following)
                reason = f"efeito tardio, depois da fala seguinte ({events[following].at - ended:+.2f} s)"
            else:
                reason = "sem efeito; " + hearing(case, spoken[i])
        elif proof is None:
            reason = "efeito incompleto; " + hearing(case, spoken[i])
        elif case.kind == "once" and len(hits) > 1:
            reason = "efeito repetido"
        elif first < 0:
            reason = "agiu antes do fim da fala"
        else:
            reason = ""
        results.append(Result(case.say, not reason, reason, first, full))
    return results


def percentile(values, share):
    """Nearest rank: always a time that really happened."""
    ordered = sorted(values)
    return ordered[max(0, math.ceil(share * len(ordered)) - 1)]


def summary(results):
    times = [r.first for r in results if r.ok and r.first is not None]
    wanted = [r for r in results if next((c.kind for c in CASES if c.say == r.say), "") != "none"]
    quiet = [r for r in results if r not in wanted]
    return {
        "right": sum(r.ok for r in results), "total": len(results),
        "actions_right": sum(r.ok for r in wanted), "actions": len(wanted),
        "ignored_right": sum(r.ok for r in quiet), "ignored": len(quiet),
        "samples": len(times),
        "median_s": round(statistics.median(times), 3) if times else None,
        "p95_s": round(percentile(times, 0.95), 3) if times else None,
    }


# Preparing and running.

def fingerprint():
    return [(p.stat().st_size, p.stat().st_mtime_ns) for p in (FLUX, FLUX_CODE, GYM_BINARY)]


def check_builds():
    for path, fix in ((FLUX, "compile o Flux em Debug"), (FLUX_CODE, "compile o Flux em Debug"), (GYM_BINARY, "rode Scripts/dev/gym/build.sh")):
        if not path.is_file():
            raise Unsafe(f"Falta {path.relative_to(ROOT)}: {fix}.")
    code = FLUX_CODE.read_bytes()
    # Without these the app would open the real microphone or act on the app in front.
    for mark in (b"startScript", b"SAID %", b"onlyApp", b"hidesItself", b"Done in a test"):
        if mark not in code:
            raise Unsafe(f"O Flux compilado não tem a proteção de teste “{mark.decode()}”. Nada foi aberto.")
    if GYM_BINARY.stat().st_mtime < (ROOT / "Scripts/dev/gym/main.swift").stat().st_mtime:
        raise Unsafe("A janela de treino está desatualizada: rode Scripts/dev/gym/build.sh.")
    for model in ("mlx-community_silero-vad", "mlx-community_smart-turn-v3"):
        if not any((MODELS / model).glob("*")):
            raise Unsafe(f"O modelo {model} não está neste Mac, e o teste não baixa nada.")
    newer = [p for p in (ROOT / "Flux").rglob("*.swift") if p.stat().st_mtime > FLUX_CODE.stat().st_mtime]
    if newer:
        print(f"AVISO: {len(newer)} arquivo(s) Swift mudaram depois do build; o resultado vale para o build, não para o código atual.")


def spoken_length(path: Path) -> float:
    with wave.open(str(path)) as file:
        if (file.getframerate(), file.getnchannels(), file.getsampwidth()) != (RATE, 1, 2):
            raise Unsafe("O áudio sintético saiu em outro formato.")
        samples = array.array("h", file.readframes(file.getnframes()))
    last = next((i for i in range(len(samples) - 1, -1, -1) if abs(samples[i]) > AUDIBLE * 32_768), None)
    if last is None:
        raise Unsafe("O áudio sintético saiu mudo.")
    return last / RATE


def synthesize(folder: Path, voice: str):
    files = []
    for i, case in enumerate(CASES):
        aiff, wav = folder / f"{i}.aiff", folder / f"{i}.wav"
        subprocess.run(["say", "-v", voice, "-o", str(aiff), case.say], check=True)
        subprocess.run(["afconvert", "-f", "WAVE", "-d", f"LEI16@{RATE}", "-c", "1", str(aiff), str(wav)], check=True)
        files.append(wav)
    if any("," in str(f) for f in files):
        raise Unsafe("A pasta temporária tem vírgula no nome, e FLUX_MIC_FILES separa os arquivos por vírgula.")
    return files, [spoken_length(f) for f in files]


def settings(folder: Path):
    off = ["fastDecisions", "shareContext", "onlyMyVoice", "rememberThings", "learnSkills", "taskMemory", "trackActivity",
           "keepJournal", "speakReplies", "showHUD", "persistentPill", "allowDelegateShell", "keepWarm"]
    return ([(key, "-bool", "NO") for key in off] + [("movedToSystemModels", "-bool", "YES")] +
            [(key, "-string", value) for key, value in {
                "firstBrain": "fast", "onDemand": "local", "recognizer": "apple", "spokenLanguage": "pt",
                "userName": "Teste", "vaultPath": str(folder / "vault"), "workspacePath": str(folder / "workspace"),
            }.items()])


def processes():
    listing = subprocess.run(["ps", "-axo", "pid=,ppid=,comm="], capture_output=True, text=True, check=True).stdout
    for line in listing.splitlines():
        pid, parent, command = line.split(None, 2)
        yield int(pid), int(parent), command


def gym_pids():
    return [pid for pid, _, command in processes() if Path(command).name == "FluxGym"]


def is_ours(pid: int) -> bool:
    return any(p == pid and command == str(GYM_BINARY) for p, _, command in processes())


def watch(flux, gym: int, before):
    """Raises as soon as the run stops being isolated."""
    if flux.poll() is not None:
        raise Unsafe("O Flux de teste fechou sozinho.")
    running = list(processes())
    if not any(pid == gym and command == str(GYM_BINARY) for pid, _, command in running):
        raise Unsafe("A janela de treino fechou no meio do teste.")
    if any(parent == flux.pid and re.search(r"claude|codex", command, re.I) for _, parent, command in running):
        raise Unsafe("O Flux de teste chamou um modelo remoto.")
    if fingerprint() != before:
        raise Unsafe("O Flux ou a janela de treino foi recompilado durante o teste.")


def read(path: Path) -> str:
    return path.read_text(errors="replace") if path.exists() else ""


def require_unlocked():
    output = subprocess.run(["ioreg", "-n", "Root", "-d1", "-a"], capture_output=True, check=True, timeout=4).stdout
    sessions = plistlib.loads(output).get("IOConsoleUsers", [])
    if not sessions or any(s.get("CGSSessionScreenIsLocked") for s in sessions):
        raise Unsafe("Sessão bloqueada ou não disponível. A medição de cliques seria inválida.")


def run_round(folder: Path, files, lengths, gap: float) -> List[Result]:
    require_unlocked()
    if gym_pids():
        raise Unsafe("Já existe uma janela de treino aberta. Feche-a ou espere o outro teste.")
    folder.mkdir()
    before = fingerprint()
    profile = "VoiceLatency" + uuid.uuid4().hex[:10]
    domain = "io.github.paulomoguerra.flux." + profile.lower()
    support = Path.home() / "Library/Application Support" / f"Flux-{profile}"
    events, output = folder / "gym.events", folder / "flux.log"
    gym, flux = None, None
    try:
        for key, kind, value in settings(folder):
            subprocess.run(["defaults", "write", domain, key, kind, value], check=True)
        subprocess.run(["open", "-n", "-g", "--env", f"GYM_LOG={events}", str(GYM)], check=True)
        deadline = time.time() + 10
        while " ready" not in read(events):
            if time.time() > deadline:
                raise Unsafe("A janela de treino não abriu.")
            time.sleep(0.1)
        found = re.search(r" pid (\d+)$", read(events), re.M)
        if not found or not is_ours(int(found[1])):
            raise Unsafe("Não consegui confirmar qual é a janela de treino.")
        gym = int(found[1])

        env = {k: v for k, v in os.environ.items() if not re.search(r"^(FLUX_|GYM)|(_API_KEY|_TOKEN)$", k)}
        env.update(FLUX_ONLY_APP=GYM_BUNDLE, FLUX_ONLY_PID=str(gym), FLUX_QUIET="1",
                   FLUX_MIC_FILES=",".join(map(str, files)), FLUX_MIC_GAP=str(gap))
        with open(output, "w") as out:
            flux = subprocess.Popen([str(FLUX), "--profile", profile, "--converse"], env=env, cwd=folder,
                                    stdin=subprocess.DEVNULL, stdout=out, stderr=subprocess.DEVNULL)
        started, finish = time.time(), None
        check_session = started + 3
        limit = started + 45 + sum(lengths) + (gap + 1) * len(files)
        while finish is None or time.time() < finish:
            time.sleep(0.5)
            watch(flux, gym, before)
            if time.time() >= check_session:
                require_unlocked()
                check_session = time.time() + 3
            log = read(output)
            if re.search(r"^(CODEX READY|LUNA )", log, re.M):
                raise Unsafe("O Flux de teste preparou um modelo remoto.")
            spoken = len(flux_log(log)[0])
            if not spoken and time.time() - started > 45:
                hint = " O build Debug está sem permissão de Microfone." if "microphone is off" in log else ""
                raise Unsafe("O Flux de teste não começou a ouvir." + hint)
            if finish is None and spoken == len(files):
                finish = time.time() + gap
            if time.time() > limit:
                break
        require_unlocked()
        spoken, held = flux_log(read(output))
        return judge(CASES, lengths, spoken, gym_events(read(events)), held)
    finally:
        if flux and flux.poll() is None:
            flux.terminate()
            try:
                flux.wait(timeout=5)
            except subprocess.TimeoutExpired:
                flux.kill()
                flux.wait()
        # None was open before this round, so one running from our build is the one opened here.
        for pid in [gym] if gym else gym_pids():
            if is_ours(pid):
                os.kill(pid, signal.SIGTERM)
        subprocess.run(["defaults", "delete", domain], stderr=subprocess.DEVNULL)
        (Path.home() / "Library/Preferences" / f"{domain}.plist").unlink(missing_ok=True)
        shutil.rmtree(support, ignore_errors=True)


def show(results, rounds: int):
    for case in CASES:
        mine = [r for r in results if r.say == case.say]
        times = [r.first for r in mine if r.ok and r.first is not None]
        full = [r.full for r in mine if r.ok and r.full is not None]
        took = f"{statistics.median(times):5.2f} s" if times else "    –  "
        extra = f"  (completo em {statistics.median(full):.2f} s)" if case.done and full else ""
        print(f"{sum(r.ok for r in mine)}/{len(mine)}  {took}  {case.say}{extra}")
        for reason in sorted({r.reason for r in mine if r.reason}):
            print(f"                falhou: {reason}")
    total = summary(results)
    print(f"\nAções confirmadas na janela: {total['actions_right']}/{total['actions']}   "
          f"Falas paralelas sem ação na janela: {total['ignored_right']}/{total['ignored']}   Rodadas: {rounds}")
    if total["samples"]:
        print(f"Fim da fala até o primeiro efeito: mediana {total['median_s']:.2f} s, p95 {total['p95_s']:.2f} s "
              f"({total['samples']} amostras, só ações confirmadas)")
        if total["samples"] < 20:
            print("Com menos de 20 amostras, o p95 é o pior tempo medido. Use --rounds 3.")
    else:
        print("Nenhuma ação confirmada, então não há tempo para informar.")
    return total


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--check", action="store_true", help="only check the builds and the speech files")
    parser.add_argument("--rounds", type=int, choices=range(1, 11), default=1, metavar="1-10")
    parser.add_argument("--gap", type=float, default=6, help="seconds of silence between commands, 4 to 15 (default 6)")
    parser.add_argument("--voice", default="Luciana")
    parser.add_argument("--json", type=Path, metavar="FILE", help="also write the numbers, without transcripts")
    parser.add_argument("--keep", action="store_true", help="keep the raw logs, which hold the synthetic transcripts")
    options = parser.parse_args()
    if not 4 <= options.gap <= 15:
        parser.error("--gap must be between 4 and 15")
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(2))   # so the cleanup below still runs

    folder = Path(tempfile.mkdtemp(prefix="flux-latency-")).resolve()
    try:
        check_builds()
        files, lengths = synthesize(folder, options.voice)
        if options.check:
            print(f"Pronto para medir: {len(files)} falas, cerca de {15 + sum(lengths) + options.gap * len(files):.0f} s por rodada.")
            return 0
        results = []
        for number in range(1, options.rounds + 1):
            print(f"Rodada {number} de {options.rounds}…", flush=True)
            results += run_round(folder / f"round-{number}", files, lengths, options.gap)
        total = show(results, options.rounds)
        if options.json:
            options.json.write_text(json.dumps({"summary": total, "results": [r._asdict() for r in results]}, ensure_ascii=False, indent=2) + "\n")
        return 0 if total["right"] == total["total"] else 1
    except Unsafe as problem:
        print(f"Medição inválida: {problem}", file=sys.stderr)
        return 2
    except subprocess.CalledProcessError as problem:
        print(f"Medição inválida: {Path(problem.cmd[0]).name} falhou com código {problem.returncode}.", file=sys.stderr)
        return 2
    except KeyboardInterrupt:
        print("Medição interrompida.", file=sys.stderr)
        return 2
    finally:
        if options.keep:
            print("Registros brutos em", folder)
        else:
            shutil.rmtree(folder, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())
