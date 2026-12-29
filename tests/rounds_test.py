"""Tries walk/rounds.py with good and with wrong step files and measurements."""
import copy, unittest
from pathlib import Path
import rounds

FILE = "# What it does.\n# rounds: 8\n# minutes: 6\nstep one\n"


def measured(count, states=("playing", "still")):
    sides, now = {"base": [], "head": []}, 1000
    for turn in range(1, count + 1):
        for side in ("base", "head") if turn % 2 else ("head", "base"):
            for name in states:
                now += 40
                sides[side].append({"name": name, "round": turn, "at": now})
    return sides


class Rounds(unittest.TestCase):
    def test_reads_whole_numbers(self):
        self.assertEqual(rounds.read(FILE), (8, 360))
        self.assertEqual(rounds.read("# rounds: 1\n"), (1, 1500))
        self.assertEqual(rounds.read(FILE.replace("8", "12").replace("6", "4")), (12, 240))

    def test_refuses_missing_double_and_odd_lines(self):
        for text in ("step one\n", FILE + "# rounds: 8\n", FILE.replace(": 8", ": 08"), FILE.replace(": 8", ": 0"), FILE.replace(": 8", ": 8 "), FILE.replace(": 8", ": eight"), FILE.replace(": 8", ":8"),
                     FILE + "#rounds: 4\n", FILE + "# Rounds: 4\n", "# rounds: 8\n", FILE + "# minutes: 2\n", FILE.replace(": 6", ": 6.5")):
            with self.assertRaises(ValueError, msg=text): rounds.read(text)

    def test_refuses_more_than_the_job_can_finish(self):
        with self.assertRaisesRegex(ValueError, "need up to 154 minutes, the job has 120"): rounds.read(FILE.replace("8", "12"))

    def test_the_step_files_and_the_job_agree(self):
        for file in Path("drivers").glob("*/*.sh"): rounds.read(file.read_text())
        walk = Path(".github/workflows/real-app.yml").read_text().split("\n  walk:\n")[1]
        self.assertIn(f"    timeout-minutes: {rounds.LIMIT}\n", walk)

    def test_takes_a_whole_measurement(self):
        for count in (1, 2, 8, 12): self.assertEqual(rounds.wrong(measured(count), count), [])
        self.assertEqual(rounds.wrong({"base": [], "head": []}, 1), [])

    def test_refuses_what_is_missing_double_or_out_of_order(self):
        good = measured(8)
        def broken(change):
            sides = copy.deepcopy(good); change(sides); return rounds.wrong(sides, 8)
        def half(sides): # a state in only four rounds, on both sides
            for side in sides: sides[side] = [one for one in sides[side] if one["name"] != "still" or one["round"] % 2]
        def swap(sides): sides["base"][0], sides["base"][2] = sides["base"][2], sides["base"][0]
        cases = {"half": half, "one missing": lambda s: s["head"].pop(5), "one twice": lambda s: s["base"].append(s["base"][-1]), "another number": lambda s: s["head"][3].update(round=7),
                 "swapped": swap, "a side without the state": lambda s: s.update(base=[one for one in s["base"] if one["name"] == "playing"]),
                 "one side first": lambda s: [one.update(at=one["at"] + 100000) for one in s["head"]], "the same time": lambda s: s["head"][0].update(at=s["base"][1]["at"])}
        for name, change in cases.items(): self.assertTrue(broken(change), name)
        self.assertTrue(rounds.wrong({"base": [], "head": []}, 8))
        self.assertTrue(rounds.wrong(good, 9))


if __name__ == "__main__": unittest.main()
