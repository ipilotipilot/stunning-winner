"""Run: python -m unittest -v. No external dependencies."""
import contextlib
import io
import itertools
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

import game


GAME = Path(__file__).with_name("game.py")
FINAL_TITLES = {"1": "Первый утренний", "2": "Сухая черта", "3": "Две зелёные"}


def safe_route(role, stops, choices, finish):
    commands = ["1", role]
    for i, (stop, choice) in enumerate(zip(stops, choices)):
        commands += [stop] + ["2"] * game.STOPS[stop][3] + [choice]
        if i == 0:
            commands += ["1"]
    return commands + ["4"] + ["2"] * game.FINAL[3] + [finish]


class CLITests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.slot = Path(self.temp.name) / "slot.json"

    def run_cli(self, commands):
        data = "\n".join(commands) + ("\n" if commands else "")
        result = subprocess.run([sys.executable, "-X", "utf8", str(GAME), "--save-file", str(self.slot)],
                                input=data, capture_output=True, encoding="utf-8", timeout=5,
                                env=dict(os.environ, PYTHONDONTWRITEBYTECODE="1"))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stderr, "")
        return result.stdout

    def test_all_three_successful_endings_through_real_entry_point(self):
        for finish in FINAL_TITLES:
            with self.subTest(finish=finish):
                out = self.run_cli(safe_route("3", ["1", "3"], ["1", "2"], finish))
                self.assertIn("ФИНАЛ: " + FINAL_TITLES[finish], out)
                self.assertIn("Анна", out)
                self.assertIn("связь", out)

    def test_impulse_repair_and_progression(self):
        # Mechanic: rush the first wave, stop to repair, use an impulse, fit armour.
        out = self.run_cli(["1", "1", "3", "1", "4", "3", "1", "2", "4"] + ["2"] * 7 + ["1"])
        self.assertIn("корпус 10/12", out)
        self.assertIn("корпус 12/12 · заряды 1/5", out)
        self.assertIn("Корпус: 15/15", out)
        self.assertIn("ФИНАЛ: Первый утренний", out)

    def test_loss_through_real_entry_point(self):
        out = self.run_cli(["1", "3", "2", "1", "1", "1", "1", "1",
                            "1", "1", "1", "2", "4", "1", "1"])
        self.assertIn("ФИНАЛ: Последний огонёк", out)

    def test_save_resume_and_finish_from_original_prompt(self):
        commands = safe_route("2", ["2"], ["2"], "2")
        pos = commands.index("4")
        out = self.run_cli(commands[:pos] + ["5", "6"])
        self.assertIn("Смена записана", out)
        self.assertTrue(self.slot.exists())
        resumed = self.run_cli(["2"] + commands[pos:])
        self.assertIn("Подключено: маховик", resumed)
        self.assertIn("ФИНАЛ: Сухая черта", resumed)

    def test_missing_corrupt_invalid_save_and_eof(self):
        self.assertIn("пока нет", self.run_cli(["2", "3"]))
        for contents in ("{", "[]", '{"version": 999}', " " * 9000):
            self.slot.write_text(contents, encoding="utf-8")
            self.assertIn("не читается", self.run_cli(["2"]))
        payload = {"version": 1, "driver": game.asdict(game.new_driver("Механик"))}
        payload["driver"]["visited"] = [["3"]]
        self.slot.write_text(json.dumps(payload), encoding="utf-8")
        self.assertIn("не читается", self.run_cli(["2"]))
        self.assertIn("Смена закрыта", self.run_cli([]))

    def test_no_write_without_save_and_bad_input_does_not_consume_a_turn(self):
        run = self.run_cli(["", "?", "статус", "1", "2", "1", "8", "status", "1", "выход"])
        self.assertIn("Нет такого варианта", run)
        self.assertIn("Путь 2/5", run)
        self.assertFalse(self.slot.exists())

    def test_all_station_orders_roles_choices_and_legal_endings(self):
        paths = 0
        for role in "123":
            for length in (1, 2):
                for stops in itertools.permutations("123", length):
                    for choices in itertools.product("12", repeat=length):
                        for finish in ("123" if len(set(choices)) == 2 else "12"):
                            with self.subTest(role=role, stops=stops, choices=choices, finish=finish):
                                seq = safe_route(role, stops, choices, finish)
                                out = io.StringIO()
                                with contextlib.redirect_stdout(out), patch("builtins.input", side_effect=seq):
                                    game.play(self.slot)
                                self.assertIn("ФИНАЛ: " + FINAL_TITLES[finish], out.getvalue())
                                paths += 1
        self.assertEqual(paths, 216)

    def test_empty_battery_and_unnecessary_repair_do_not_consume_resources(self):
        d = game.new_driver("Радист")
        self.assertIsNone(game.move(d, 3, "4"))
        self.assertEqual((d.hull, d.stock), (10, 4))
        d.stock = 0
        self.assertIsNone(game.move(d, 3, "3"))
        self.assertEqual((d.hull, d.stock), (10, 0))
        for _ in range(8):
            game.move(d, 0, "2")
        self.assertEqual(d.stock, 5)

    def test_loitering_causes_leak_even_when_coasting(self):
        out = self.run_cli(["1", "3", "1", "2", "2", "2", "2", "2", "1", "1", "выход"])
        self.assertIn("Течь: −1 корпуса", out)
        self.assertIn("Корпус: 8/10", out)

    def test_failed_save_is_recoverable(self):
        bad = Path(self.temp.name) / "no-such-directory" / "slot.json"
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            game.save(game.new_driver("Механик"), bad)
        self.assertIn("Игра продолжается", out.getvalue())


if __name__ == "__main__":
    unittest.main()
