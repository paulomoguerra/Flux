#!/usr/bin/env python3
"""Offline checks of how voice_latency.py reads its logs. Opens no app: python3 Scripts/dev/gym/test_voice_latency.py"""
import unittest
from unittest.mock import patch
import plistlib

import voice_latency as v

SAVE = v.Case("Clica em salvar.", "once", r"press Salvar")
DOWN = v.Case("Rola pra baixo.", "down")
UP = v.Case("Rola para cima.", "up")
TYPE = v.Case("Escreve bom dia na mensagem.", "type", r"message \S.*", r"message bom dia\W*")
TALK = v.Case("Amor, você pegou a chave do carro?", "none")


def run(cases, gym, flux=""):
    """Each command takes 2 s to say and they end at 100, 110, 120…"""
    said = "\n".join(f"SAID {100 + 10 * i}.000 {i}.wav" for i in range(len(cases)))
    spoken, held = v.flux_log(said + "\n" + flux)
    return v.judge(cases, [2.0] * len(cases), spoken, v.gym_events(gym), held)


class Judging(unittest.TestCase):
    @patch("voice_latency.subprocess.run")
    def test_a_locked_session_invalidates_the_measurement(self, run):
        for sessions in ([], [{"CGSSessionScreenIsLocked": True}]):
            run.return_value.stdout = plistlib.dumps({"IOConsoleUsers": sessions})
            with self.assertRaises(v.Unsafe):
                v.require_unlocked()
        run.return_value.stdout = plistlib.dumps({"IOConsoleUsers": [{"CGSSessionOnConsoleKey": True}]})
        v.require_unlocked()

    def fails(self, result, reason):
        self.assertFalse(result.ok)
        self.assertIn(reason, result.reason)

    def test_confirmed_press_is_timed_from_the_last_word(self):
        result, = run([SAVE], "90.000 pid 7\n90.100 ready\n100.500 active\n100.750 press Salvar")
        self.assertTrue(result.ok)
        self.assertAlmostEqual(result.first, 0.75)

    def test_reply_without_effect_is_a_failure(self):
        result, = run([SAVE], "", "08:11:04 [user] Clica em salvar\nTOLD 100.9 Salvei.\n08:11:04 [flux] Salvei.")
        self.fails(result, "sem efeito; reconheceu a fala, respondeu")

    def test_failures_never_repeat_what_was_heard(self):
        result, = run([SAVE], "", "8:11:04 AM [user] segredo do cofre")
        self.fails(result, "reconheceu outra coisa, não respondeu")
        self.assertNotIn("segredo", str(result))

    def test_wrong_repeated_and_early_effects(self):
        self.fails(run([SAVE], "100.5 press Salvar\n100.9 press Enviar")[0], "efeito errado")
        self.fails(run([SAVE], "100.5 press Salvar\n100.9 press Salvar")[0], "efeito repetido")
        self.fails(run([SAVE], "99.5 press Salvar")[0], "antes do fim da fala")

    def test_effect_after_the_next_command_belongs_to_the_first(self):
        late, talk = run([SAVE, TALK], "108.500 press Salvar")
        self.fails(late, "efeito tardio")
        self.assertTrue(talk.ok)

    def test_scroll_needs_the_right_direction(self):
        down, up = run([DOWN, UP], "90.0 scroll 0\n100.4 scroll 40\n100.6 scroll 300\n110.5 scroll 120\n110.7 scroll 0")
        self.assertTrue(down.ok and up.ok)
        self.assertAlmostEqual(down.first, 0.4)
        self.assertAlmostEqual(up.first, 0.5)
        self.fails(run([UP], "100.4 scroll 40")[0], "efeito errado")
        self.fails(run([UP], "100.4 scroll 0")[0], "sem efeito")

    def test_typing_is_timed_at_the_first_letter_but_needs_the_whole_text(self):
        result, = run([TYPE], "100.60 key B\n100.61 message B\n101.00 message Bom dia")
        self.assertTrue(result.ok)
        self.assertAlmostEqual(result.first, 0.61)
        self.assertAlmostEqual(result.full, 1.0)
        self.fails(run([TYPE], "100.61 message B")[0], "efeito incompleto")
        self.fails(run([TYPE], "100.61 message B\n101.0 message bom dia na mensagem")[0], "efeito incompleto")

    def test_talk_may_cause_nothing_not_even_a_key(self):
        self.assertTrue(run([TALK], "")[0].ok)
        self.fails(run([TALK], "100.5 key a")[0], "agiu sem pedido")

    def test_action_held_outside_the_window_is_a_failure(self):
        self.fails(run([SAVE], "100.5 press Salvar", "DID 100.700 open_app Safari")[0], "fora da janela")

    def test_never_spoken(self):
        self.fails(v.judge([SAVE], [2.0], {}, [], [])[0], "não chegou a ser falado")


class Numbers(unittest.TestCase):
    def test_only_confirmed_actions_are_timed(self):
        say = [c.say for c in v.CASES if c.kind != "none"]
        talk = next(c.say for c in v.CASES if c.kind == "none")
        total = v.summary([v.Result(say[0], True, "", 1.0), v.Result(say[1], False, "efeito errado", 9.0), v.Result(talk, True, "")])
        self.assertEqual((total["median_s"], total["p95_s"], total["samples"]), (1.0, 1.0, 1))
        self.assertEqual((total["actions_right"], total["actions"], total["ignored_right"]), (1, 2, 1))
        self.assertIsNone(v.summary([])["median_s"])

    def test_p95_is_the_nearest_rank(self):
        self.assertEqual(v.percentile(range(1, 101), 0.95), 95)
        self.assertEqual(v.percentile([3, 1, 2], 0.95), 3)


class Isolation(unittest.TestCase):
    def test_profile_answers_on_this_mac_and_keeps_nothing(self):
        saved = {key: value for key, _, value in v.settings(v.Path("/tmp/x"))}
        self.assertEqual((saved["firstBrain"], saved["onDemand"], saved["recognizer"]), ("fast", "local", "apple"))
        for key in ("fastDecisions", "shareContext", "onlyMyVoice", "rememberThings", "trackActivity", "keepJournal"):
            self.assertEqual(saved[key], "NO")
        self.assertTrue(saved["vaultPath"].startswith("/tmp/x/"))


if __name__ == "__main__":
    unittest.main()
